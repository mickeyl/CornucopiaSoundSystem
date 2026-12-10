import Foundation

/// One channel of the deterministic 50 Hz state contract shared by the host
/// chip renderer and the exported OCS player.
public struct OCSPlaybackReferenceChannel: Codable, Equatable, Sendable {
    public var basePeriod: UInt16
    public var effectivePeriod: UInt16
    public var baseVolume: UInt8
    public var effectiveVolume: UInt8
    public var instrumentGain: UInt8
    public var frameByteOffset: UInt16?
    public var macroPosition: UInt16?
    public var gateSubstep: UInt8?
    public var gateOpen: Bool
    public var preciseGlidePeriod: UInt32
    public var preciseGlideTargetPeriod: UInt16
    public var preciseGlideSpeed: UInt32
    public var triggered: Bool

    public init(
        basePeriod: UInt16 = 0,
        effectivePeriod: UInt16 = 0,
        baseVolume: UInt8 = 0,
        effectiveVolume: UInt8 = 0,
        instrumentGain: UInt8 = 0,
        frameByteOffset: UInt16? = nil,
        macroPosition: UInt16? = nil,
        gateSubstep: UInt8? = nil,
        gateOpen: Bool = true,
        preciseGlidePeriod: UInt32 = 0,
        preciseGlideTargetPeriod: UInt16 = 0,
        preciseGlideSpeed: UInt32 = 0,
        triggered: Bool = false
    ) {
        self.basePeriod = basePeriod
        self.effectivePeriod = effectivePeriod
        self.baseVolume = baseVolume
        self.effectiveVolume = effectiveVolume
        self.instrumentGain = instrumentGain
        self.frameByteOffset = frameByteOffset
        self.macroPosition = macroPosition
        self.gateSubstep = gateSubstep
        self.gateOpen = gateOpen
        self.preciseGlidePeriod = preciseGlidePeriod
        self.preciseGlideTargetPeriod = preciseGlideTargetPeriod
        self.preciseGlideSpeed = preciseGlideSpeed
        self.triggered = triggered
    }
}

/// The intended chip-visible state after one PAL VBlank tick.
public struct OCSPlaybackReferenceTick: Codable, Equatable, Sendable {
    public var frame: Int
    public var flatRow: Int
    public var order: Int
    public var pattern: Int
    public var localRow: Int
    public var tick: Int
    public var rowTicks: Int
    public var channels: [OCSPlaybackReferenceChannel]

    public init(
        frame: Int,
        flatRow: Int,
        order: Int,
        pattern: Int,
        localRow: Int,
        tick: Int,
        rowTicks: Int,
        channels: [OCSPlaybackReferenceChannel]
    ) {
        self.frame = frame
        self.flatRow = flatRow
        self.order = order
        self.pattern = pattern
        self.localRow = localRow
        self.tick = tick
        self.rowTicks = rowTicks
        self.channels = channels
    }
}

public struct OCSPlaybackReferenceTrace: Codable, Equatable, Sendable {
    public static let formatVersion = 1

    public var formatVersion: Int
    public var songTitle: String
    public var ticks: [OCSPlaybackReferenceTick]

    public init(songTitle: String, ticks: [OCSPlaybackReferenceTick]) {
        self.formatVersion = Self.formatVersion
        self.songTitle = songTitle
        self.ticks = ticks
    }
}

/// A deliberately small, pure reference player for the chip contract. It
/// starts with baseline volume/pitch plus the native Gxx/Hxx and wavetable
/// macro paths because those are the first parity fixtures. Additional tracker
/// effects can be added here only together with a focused fixture.
public enum OCSPlaybackReferencePlayer {
    public static func traceOnePass(
        song: PaulincheSong,
        oscillatorHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom,
        wavetableLayouts: [Int: OCSWavetableExportLayout] = [:]
    ) -> OCSPlaybackReferenceTrace {
        // The reference models the OCS player only; another target's song
        // has no OCS trace.
        guard song.soundTarget == .amigaOCS else {
            return OCSPlaybackReferenceTrace(songTitle: song.title, ticks: [])
        }
        let rows = flattenedRows(song: song)
        guard !rows.isEmpty else {
            return OCSPlaybackReferenceTrace(songTitle: song.title, ticks: [])
        }

        var player = Player(
            song: song,
            rows: rows,
            oscillatorHeadroom: oscillatorHeadroom,
            wavetableLayouts: wavetableLayouts
        )
        let expectedFrames = rows.indices.reduce(into: 0) { result, rowStreamIndex in
            result += PlaybackTiming.effectiveTicksPerRow(
                baseSpeed: song.speed,
                groove: song.groove,
                rowStreamIndex: rowStreamIndex
            )
        }
        return OCSPlaybackReferenceTrace(
            songTitle: song.title,
            ticks: (0..<expectedFrames).compactMap { _ in player.advance() }
        )
    }

    private struct FlatRow {
        var flatIndex: Int
        var order: Int
        var pattern: Int
        var localRow: Int
        var row: PatternRow
    }

    private struct MacroState {
        var macro: WavetableTickMacro
        var layout: OCSWavetableExportLayout
        var tick: Int
        var anchorTick: Int?
        var preludeTicksRemaining: Int
    }

    private struct ChannelState {
        var selectedInstrument: Int?
        var soundingInstrument: Int?
        var cachedMacro: (macro: WavetableTickMacro, layout: OCSWavetableExportLayout, beatSynced: Bool, preludeWords: Int, patternTimbre: Bool)?
        var activeMacro: MacroState?
        var isActive = false
        var basePeriod: UInt16 = 0
        var effectivePeriod: UInt16 = 0
        var targetPeriod: UInt16 = 0
        var logicalVolume: UInt8 = 0
        var effectiveVolume: UInt8 = 0
        var instrumentGain: UInt8 = 0
        var effectCode: String?
        var effectArgument: UInt8 = 0
        var preciseGlidePeriod: UInt32 = 0
        var preciseGlideSpeed: UInt32 = 0
        var vibratoSpeed = 0
        var vibratoDepth = 0
        var vibratoPhase = 0
        var volumeSlideArgument = UInt8(0)
        var gateMultiplier = 1
        var gateMask = UInt8(1)
        var gateSubstep: UInt8?
        var gateOpen = true
        var frameByteOffset: UInt16?
        var macroPosition: UInt16?
        var nativeReleaseScale = 0
        var nativeReleaseStep = 0
        var nativeReleaseActive = false
        var triggered = false
    }

    private struct Player {
        var song: PaulincheSong
        var rows: [FlatRow]
        var oscillatorHeadroom: Double
        var wavetableLayouts: [Int: OCSWavetableExportLayout]
        var channels: [ChannelState]
        var frame = 0
        var nextFlatRow = 0
        var currentRow: FlatRow?
        var tickInRow: Int
        var rowTicks: Int
        var rowStreamIndex = 0
        var speed: Int
        var songModulation: SongBankModulationPlan

        init(
            song: PaulincheSong,
            rows: [FlatRow],
            oscillatorHeadroom: Double,
            wavetableLayouts: [Int: OCSWavetableExportLayout]
        ) {
            self.song = song
            self.songModulation = SongBankModulationPlan(song: song)
            self.rows = rows
            self.oscillatorHeadroom = WavetableInstrument.clampedOscillatorHeadroom(oscillatorHeadroom)
            self.wavetableLayouts = wavetableLayouts
            self.channels = Array(repeating: ChannelState(), count: min(4, max(1, song.channelCount)))
            self.speed = min(31, max(1, song.speed))
            self.rowTicks = self.speed
            self.tickInRow = self.speed
        }

        mutating func advance() -> OCSPlaybackReferenceTick? {
            guard nextFlatRow < rows.count || currentRow != nil else { return nil }
            frame += 1
            for index in channels.indices {
                channels[index].triggered = false
                channels[index].effectivePeriod = channels[index].basePeriod
                channels[index].effectiveVolume = scaledVolume(
                    channels[index].logicalVolume,
                    gain: channels[index].instrumentGain
                )
                channels[index].frameByteOffset = nil
                channels[index].macroPosition = nil
                channels[index].gateSubstep = nil
                channels[index].gateOpen = true
            }

            let nextTick = tickInRow + 1
            if nextTick >= rowTicks {
                guard nextFlatRow < rows.count else { return nil }
                tickInRow = 0
                rowTicks = PlaybackTiming.effectiveTicksPerRow(
                    baseSpeed: speed,
                    groove: song.groove,
                    rowStreamIndex: rowStreamIndex
                )
                currentRow = rows[nextFlatRow]
                nextFlatRow += 1
                processCurrentRow()
                rowStreamIndex += 1
            } else {
                tickInRow = nextTick
                applyTickEffects()
            }

            applyWavetableMacros()
            if !songModulation.isEmpty {
                for index in channels.indices where channels[index].isActive {
                    guard let selected = channels[index].soundingInstrument,
                          song.instruments.indices.contains(selected),
                          let bankFrame = songModulation.frameIndex(instrument: song.instruments[selected], atTick: self.frame - 1),
                          case let .wavetable(wave) = song.instruments[selected] else { continue }
                    let layout = wavetableLayouts[selected]
                        ?? OCSWavetableExportLayout(sourceFrameSize: wave.frameSize, targetFrameSize: wave.frameSize)
                    channels[index].frameByteOffset = UInt16(clamping: layout.frameByteOffset(bankFrame))
                }
            }
            applyNativeReleases()
            applyRhythmicGates()

            guard let currentRow else { return nil }
            return OCSPlaybackReferenceTick(
                frame: frame,
                flatRow: currentRow.flatIndex,
                order: currentRow.order,
                pattern: currentRow.pattern,
                localRow: currentRow.localRow,
                tick: tickInRow,
                rowTicks: rowTicks,
                channels: channels.map {
                    OCSPlaybackReferenceChannel(
                        basePeriod: $0.basePeriod,
                        effectivePeriod: $0.effectivePeriod,
                        baseVolume: $0.logicalVolume,
                        effectiveVolume: $0.effectiveVolume,
                        instrumentGain: $0.instrumentGain,
                        frameByteOffset: $0.frameByteOffset,
                        macroPosition: $0.macroPosition,
                        gateSubstep: $0.gateSubstep,
                        gateOpen: $0.gateOpen,
                        preciseGlidePeriod: $0.preciseGlidePeriod,
                        preciseGlideTargetPeriod: $0.targetPeriod,
                        preciseGlideSpeed: $0.preciseGlideSpeed,
                        triggered: $0.triggered
                    )
                }
            )
        }

        mutating func processCurrentRow() {
            guard let currentRow else { return }
            for index in channels.indices {
                channels[index].effectCode = nil
                channels[index].effectArgument = 0
                channels[index].gateMultiplier = 1
                channels[index].gateMask = 1
            }

            for channelIndex in 0..<min(channels.count, currentRow.row.cells.count) {
                let cell = currentRow.row.cells[channelIndex]
                if let instrumentIndex = resolvedInstrumentIndex(cell.instrument) {
                    selectInstrument(instrumentIndex, channel: channelIndex)
                }
                if let explicitVolume = cell.explicitTrackerVolume {
                    channels[channelIndex].logicalVolume = min(64, explicitVolume)
                }
                if let effect = cell.effect {
                    channels[channelIndex].effectCode = effect.code.uppercased()
                    channels[channelIndex].effectArgument = effect.argument
                    if effect.code.uppercased() == EffectCommand.preciseTonePortamentoCode,
                       let rate = effect.tonePortamentoRate
                    {
                        channels[channelIndex].preciseGlideSpeed = preciseRateFixed(
                            rate,
                            periodScale: bakedPeriodScale(
                                instrumentIndex: channels[channelIndex].selectedInstrument
                            )
                        )
                        if cell.note != nil {
                            channels[channelIndex].preciseGlidePeriod =
                                UInt32(channels[channelIndex].basePeriod) << 16
                        }
                    } else if effect.code.uppercased() == EffectCommand.rhythmicGateCode,
                              let multiplier = effect.rhythmicGateMultiplier,
                              let mask = effect.rhythmicGateMask
                    {
                        channels[channelIndex].gateMultiplier = multiplier
                        channels[channelIndex].gateMask = mask
                    } else if effect.isNativeNoteOff {
                        let ticks = max(1, Int(effect.argument))
                        channels[channelIndex].nativeReleaseScale = 256
                        channels[channelIndex].nativeReleaseStep = (256 + ticks - 1) / ticks
                        channels[channelIndex].nativeReleaseActive = true
                    } else if effect.code.uppercased() == "F" {
                        let value = Int(effect.argument)
                        if value > 0, value < 32 {
                            speed = value
                        }
                    }
                }

                guard let note = cell.note else {
                    applyTrackerEffectMemory(cell.effect, channel: channelIndex)
                    channels[channelIndex].effectiveVolume = scaledVolume(
                        channels[channelIndex].logicalVolume,
                        gain: channels[channelIndex].instrumentGain
                    )
                    continue
                }
                let period = tunedPeriod(
                    cell: cell,
                    note: note,
                    instrumentIndex: channels[channelIndex].selectedInstrument
                )
                if cell.effect?.isLegato == true {
                    // The player's tie branch retargets every period word on
                    // tick 0 and never restarts DMA or the macro.
                    channels[channelIndex].basePeriod = period
                    channels[channelIndex].effectivePeriod = period
                    channels[channelIndex].targetPeriod = period
                    channels[channelIndex].preciseGlidePeriod = UInt32(period) << 16
                    channels[channelIndex].effectiveVolume = scaledVolume(
                        channels[channelIndex].logicalVolume,
                        gain: channels[channelIndex].instrumentGain
                    )
                    continue
                }
                if isTonePortamento(cell.effect), channels[channelIndex].isActive {
                    channels[channelIndex].targetPeriod = period
                    continue
                }

                channels[channelIndex].basePeriod = period
                channels[channelIndex].effectivePeriod = period
                channels[channelIndex].targetPeriod = period
                channels[channelIndex].preciseGlidePeriod = UInt32(period) << 16
                channels[channelIndex].effectiveVolume = scaledVolume(
                    channels[channelIndex].logicalVolume,
                    gain: channels[channelIndex].instrumentGain
                )
                channels[channelIndex].soundingInstrument = channels[channelIndex].selectedInstrument
                channels[channelIndex].isActive = channels[channelIndex].selectedInstrument != nil
                channels[channelIndex].triggered = channels[channelIndex].isActive
                channels[channelIndex].vibratoSpeed = 0
                channels[channelIndex].vibratoDepth = 0
                channels[channelIndex].vibratoPhase = 0
                applyTrackerEffectMemory(cell.effect, channel: channelIndex)
                if cell.effect?.isNativeNoteOff != true {
                    channels[channelIndex].nativeReleaseActive = false
                    channels[channelIndex].nativeReleaseScale = 0
                    channels[channelIndex].nativeReleaseStep = 0
                }
                if let cachedMacro = channels[channelIndex].cachedMacro,
                   !cachedMacro.macro.isStatic || songModulation.frameIndex(instrument: channels[channelIndex].selectedInstrument.map { song.instruments[$0] }, atTick: frame - 1) != nil {
                    channels[channelIndex].activeMacro = MacroState(
                        macro: cachedMacro.patternTimbre ? cachedMacro.macro.anchoringTimbre(atTick:
                            WavetableTimbreClock.patternTick(row: currentRow.localRow, baseSpeed: song.speed, groove: song.groove)
                        ) : cachedMacro.macro,
                        layout: cachedMacro.layout,
                        tick: 0,
                        anchorTick: cachedMacro.beatSynced && !cachedMacro.patternTimbre
                            ? currentRow.localRow * max(1, song.speed)
                            : nil,
                        // Paula consumes two samples per AUDxLEN word. Use the
                        // compiled prelude and triggered hardware period, so
                        // transposition and reduced banks retain their timing.
                        preludeTicksRemaining: min(65_535, Int(
                            (UInt64(cachedMacro.preludeWords) * UInt64(period) + 35_468) / 35_469
                        ))
                    )
                } else {
                    channels[channelIndex].activeMacro = nil
                }
            }
        }

        mutating func selectInstrument(_ instrumentIndex: Int, channel: Int) {
            guard song.instruments.indices.contains(instrumentIndex) else { return }
            channels[channel].selectedInstrument = instrumentIndex
            switch song.instruments[instrumentIndex] {
                case let .sample(sample):
                    channels[channel].logicalVolume = min(64, sample.defaultVolume)
                    channels[channel].instrumentGain = quantizedGain(sample.outputLevel)
                    channels[channel].cachedMacro = nil
                case let .wavetable(wavetable):
                    let resolved = wavetable.resolvingBeatSyncedRates(
                        ticksPerBeat: PlaybackTiming.ticksPerBeat(
                            baseSpeed: song.speed,
                            groove: song.groove
                        )
                    )
                    channels[channel].logicalVolume = 64
                    channels[channel].instrumentGain = quantizedGain(
                        resolved.outputLevel * oscillatorHeadroom
                    )
                    let layout = wavetableLayouts[instrumentIndex] ?? OCSWavetableExportLayout(
                        sourceFrameSize: resolved.frameSize, targetFrameSize: resolved.frameSize
                    )
                    let preludeWords = resolved.attack == nil ? 0 : WavetableHybridCompiler.compile(
                        OCSWavetableAdapter.adapted(resolved, layout: layout)
                    ).bodyOffsetBytes / 2
                    channels[channel].cachedMacro = (
                        WavetableMacroCompiler.compile(resolved),
                        layout,
                        resolved.hasBeatSyncedRates && !resolved.synthProgram.stepSequence.isEnabled,
                        preludeWords,
                        resolved.synthProgram.timbreClock == .pattern
                    )
                case .sid:
                    channels[channel].cachedMacro = nil
            }
        }

        mutating func applyTickEffects() {
            for index in channels.indices {
                if channels[index].effectCode == EffectCommand.preciseTonePortamentoCode,
                   channels[index].preciseGlideSpeed > 0,
                   channels[index].targetPeriod > 0
                {
                    let target = UInt32(channels[index].targetPeriod) << 16
                    let current = channels[index].preciseGlidePeriod
                    if current > target {
                        channels[index].preciseGlidePeriod = max(
                            target,
                            current &- min(current, channels[index].preciseGlideSpeed)
                        )
                    } else if current < target {
                        channels[index].preciseGlidePeriod = min(
                            target,
                            current &+ channels[index].preciseGlideSpeed
                        )
                    }
                    channels[index].basePeriod = UInt16(
                        truncatingIfNeeded: channels[index].preciseGlidePeriod >> 16
                    )
                    channels[index].effectivePeriod = channels[index].basePeriod
                } else if channels[index].effectCode == "0",
                          channels[index].effectArgument > 0
                {
                    let phase = tickInRow % 3
                    let semitone = phase == 1
                        ? Int(channels[index].effectArgument >> 4)
                        : phase == 2
                            ? Int(channels[index].effectArgument & 0x0f)
                            : 0
                    let scale = Self.arpeggioPeriodScale[semitone]
                    channels[index].effectivePeriod = UInt16(clamping:
                        Int(channels[index].basePeriod) * scale / 256
                    )
                } else if channels[index].effectCode == "4"
                            || channels[index].effectCode == "6"
                {
                    let phase = channels[index].vibratoPhase & 0x3f
                    let sine = Self.vibratoSine[phase]
                    let offset = (sine * channels[index].vibratoDepth) >> 6
                    channels[index].effectivePeriod = UInt16(clamping: min(
                        856,
                        max(113, Int(channels[index].basePeriod) + offset)
                    ))
                    channels[index].vibratoPhase = (
                        channels[index].vibratoPhase + channels[index].vibratoSpeed
                    ) & 0x3f
                    if channels[index].effectCode == "6" {
                        applyVolumeSlide(channel: index)
                    }
                }
                if channels[index].nativeReleaseActive {
                    channels[index].nativeReleaseScale = max(
                        0,
                        channels[index].nativeReleaseScale - channels[index].nativeReleaseStep
                    )
                }
            }
        }

        mutating func applyTrackerEffectMemory(_ effect: EffectCommand?, channel: Int) {
            guard let effect else { return }
            switch effect.code.uppercased() {
                case "4":
                    let speed = Int(effect.argument >> 4)
                    let depth = Int(effect.argument & 0x0f)
                    if speed > 0 {
                        channels[channel].vibratoSpeed = speed
                    }
                    if depth > 0 {
                        channels[channel].vibratoDepth = depth
                    }
                case "6", "A":
                    if effect.argument > 0 {
                        channels[channel].volumeSlideArgument = effect.argument
                    }
                default:
                    break
            }
        }

        mutating func applyVolumeSlide(channel: Int) {
            let argument = channels[channel].volumeSlideArgument
            let up = Int(argument >> 4)
            let down = Int(argument & 0x0f)
            if up > 0 {
                channels[channel].logicalVolume = UInt8(clamping:
                    min(64, Int(channels[channel].logicalVolume) + up)
                )
            } else if down > 0 {
                channels[channel].logicalVolume = UInt8(clamping:
                    max(0, Int(channels[channel].logicalVolume) - down)
                )
            }
            channels[channel].effectiveVolume = scaledVolume(
                channels[channel].logicalVolume,
                gain: channels[channel].instrumentGain
            )
        }

        mutating func applyWavetableMacros() {
            for index in channels.indices {
                guard var activeMacro = channels[index].activeMacro else { continue }
                if activeMacro.preludeTicksRemaining > 0 {
                    activeMacro.preludeTicksRemaining -= 1
                    channels[index].activeMacro = activeMacro
                    continue
                }
                let entryIndex = activeMacro.macro.entryIndex(
                    atTick: activeMacro.tick,
                    anchorTick: activeMacro.anchorTick
                )
                let entry = activeMacro.macro.entries[entryIndex]
                channels[index].macroPosition = UInt16(clamping: entryIndex)
                channels[index].frameByteOffset = UInt16(
                    clamping: activeMacro.layout.frameByteOffset(entry.frameIndex)
                )
                channels[index].effectivePeriod = UInt16(clamping: max(
                    113,
                    Int(channels[index].effectivePeriod) * entry.periodScale / 256
                ))
                channels[index].effectiveVolume = UInt8(clamping:
                    Int(scaledVolume(
                        channels[index].logicalVolume,
                        gain: channels[index].instrumentGain
                    )) * entry.volumeScale / 64
                )
                activeMacro.tick += 1
                channels[index].activeMacro = activeMacro
            }
        }

        mutating func applyNativeReleases() {
            for index in channels.indices where channels[index].nativeReleaseActive {
                channels[index].effectiveVolume = UInt8(clamping:
                    Int(channels[index].effectiveVolume)
                        * channels[index].nativeReleaseScale
                        / 256
                )
            }
        }

        mutating func applyRhythmicGates() {
            for index in channels.indices {
                guard channels[index].effectCode == EffectCommand.rhythmicGateCode else {
                    continue
                }
                let multiplier = max(2, channels[index].gateMultiplier)
                let substep = min(
                    multiplier - 1,
                    (min(rowTicks - 1, max(0, tickInRow)) * multiplier) / max(1, rowTicks)
                )
                let open = channels[index].gateMask & UInt8(1 << substep) != 0
                channels[index].gateSubstep = UInt8(substep)
                channels[index].gateOpen = open
                if !open {
                    channels[index].effectiveVolume = 0
                }
            }
        }

        func resolvedInstrumentIndex(_ reference: Int?) -> Int? {
            guard let reference else { return nil }
            if song.instruments.indices.contains(reference) {
                return reference
            }
            let oneBased = reference - 1
            return song.instruments.indices.contains(oneBased) ? oneBased : nil
        }

        func tunedPeriod(cell: PatternCell, note: Note, instrumentIndex: Int?) -> UInt16 {
            let rawPeriod = Double(cell.amigaPeriod ?? note.amigaPeriod)
            let tuning: Double
            if let instrumentIndex,
               song.instruments.indices.contains(instrumentIndex),
               case let .wavetable(wavetable) = song.instruments[instrumentIndex]
            {
                tuning = wavetable.tuningSemitones
            } else {
                tuning = 0
            }
            return UInt16(clamping: max(1, Int(
                (
                    rawPeriod
                        * pow(2, -tuning / 12)
                        * (instrumentIndex.flatMap { wavetableLayouts[$0]?.periodScale } ?? 1)
                ).rounded()
            )))
        }

        func isTonePortamento(_ effect: EffectCommand?) -> Bool {
            guard let effect else { return false }
            let code = effect.code.uppercased()
            return code == "3" || code == "5" || code == EffectCommand.preciseTonePortamentoCode
        }

        func scaledVolume(_ volume: UInt8, gain: UInt8) -> UInt8 {
            UInt8(clamping: Int(volume) * Int(gain) / 64)
        }

        func quantizedGain(_ gain: Double) -> UInt8 {
            UInt8(clamping: Int((min(1, max(0, gain)) * 64).rounded()))
        }

        func preciseRateFixed(
            _ rate: Double,
            periodScale: Double = 1
        ) -> UInt32 {
            UInt32(clamping: max(
                1,
                Int((
                    max(0, rate)
                        * max(0.000_001, periodScale)
                        * 65_536
                ).rounded(.up))
            ))
        }

        func bakedPeriodScale(instrumentIndex: Int?) -> Double {
            guard let instrumentIndex,
                  song.instruments.indices.contains(instrumentIndex),
                  case let .wavetable(wavetable) = song.instruments[instrumentIndex]
            else { return 1 }
            return pow(2.0, -wavetable.tuningSemitones / 12.0)
                * (wavetableLayouts[instrumentIndex]?.periodScale ?? 1)
        }

        static let arpeggioPeriodScale = [
            256, 242, 228, 215, 203, 192, 181, 171,
            161, 152, 144, 136, 128, 121, 114, 108,
        ]
        static let vibratoSine = [
            0, 12, 25, 37, 49, 60, 71, 81, 90, 98, 106, 112, 117, 122, 125, 126,
            127, 126, 125, 122, 117, 112, 106, 98, 90, 81, 71, 60, 49, 37, 25, 12,
            0, -12, -25, -37, -49, -60, -71, -81, -90, -98, -106, -112, -117, -122, -125, -126,
            -127, -126, -125, -122, -117, -112, -106, -98, -90, -81, -71, -60, -49, -37, -25, -12,
        ]
    }

    private static func flattenedRows(song: PaulincheSong) -> [FlatRow] {
        let patterns = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        var result: [FlatRow] = []
        for (orderIndex, order) in song.orders.enumerated() {
            guard let pattern = patterns[order.patternID] else { continue }
            for _ in 0..<max(1, order.repeatCount) {
                for (localRow, row) in pattern.rows.enumerated() {
                    result.append(FlatRow(
                        flatIndex: result.count,
                        order: orderIndex,
                        pattern: pattern.id,
                        localRow: localRow,
                        row: row
                    ))
                }
            }
        }
        return result
    }
}
