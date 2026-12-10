/// The one host implementation of the SID player contract. It walks the
/// compiled program one player call at a time and emits the ordered register
/// writes of that call. The reference trace, the offline renderer and the
/// realtime renderer all run this kernel; the 6510 player is written against
/// its output and compared write for write.
///
/// Order of work in a call: on a row's first call the row is decoded (select
/// instruments, trigger notes, apply effects); then every voice either starts
/// its instrument program or advances it by one call; then the filter is
/// resolved; then the writes are emitted in canonical order.
public struct SIDPlayerKernel: Sendable {
    private struct Voice: Sendable {
        /// The instrument the next note will use: 0 for none, else index + 1
        /// into the instrument table.
        var selectedInstrument: UInt8 = 0
        /// The instrument of the sounding note, latched at its trigger so a
        /// later instrument column cannot swap tables under a running note.
        var instrument: UInt8 = 0
        /// The note as the pattern wrote it; a portamento moves towards it.
        var midiNote: UInt8 = 0
        /// Where the voice is now, in 1/256 semitones: the note, moved by
        /// slides and portamento.
        var pitch = 0
        var effect = SIDEffectOpcode.none
        var effectArgument: UInt8 = 0
        var arpeggioSemitones = 0
        var arpeggioPhase = 0
        var portamentoRate: UInt8 = 0
        /// Speed and depth nibbles of the last vibrato effect.
        var vibratoMemory: UInt8 = 0
        var effectVibratoPhase = 0
        var effectVibratoOffset = 0
        /// Note + 1 a note delay holds back, 0 for none.
        var delayedNote: UInt8 = 0
        /// False until the first note; an idle voice writes zeros.
        var isSounding = false
        var gateHeld = false
        var triggered = false
        var step: UInt8 = 0
        var stepCalls: UInt8 = 0
        var pulseWidth: Int = 0
        var pulseRising = true
        var vibratoDelay: UInt8 = 0
        var vibratoCalls: UInt8 = 0
        var vibratoOffset: Int = 0
        var vibratoRising = true
        /// Pitch and step of the last call's writes, to tell a call that
        /// had to work the pitch out anew from one that kept it.
        var writtenPitch = Int.min
        var writtenStep: UInt8 = 0
    }

    private var program: SIDCompiledProgram
    private var voices = [Voice](repeating: Voice(), count: SIDVoiceLayout.chipVoiceCount)
    private var order = 0
    private var repeatsDone = 0
    private var row = 0
    private var tick = 0
    private var rowTicks = 0
    private var speed: Int
    /// Rows played since the start; indexes the groove and never resets.
    private var rowStreamIndex = 0
    private var pass = 0
    private var pendingJumpOrder = -1
    private var pendingBreakRow = -1
    /// Chip voice whose instrument runs the filter, or -1.
    private var filterOwner = -1
    private var filterCutoff = 0
    private var selectedSample: UInt8 = 0
    /// Call of the row on which the sample voice's note cut falls, or -1.
    private var sampleCutCall = -1
    /// Host loops closed so far: pattern-loop wraps and wraps of the played
    /// range.
    private var hostLoops = 0

    /// Host-only notes from outside the pattern data, as an audition plays
    /// them. The exported player has no counterpart.
    private var hostCells = [SIDCompiledProgram.Cell?](repeating: nil, count: SIDVoiceLayout.chipVoiceCount)

    /// May change while the song plays. A position outside a new range
    /// resolves the next time the song leaves its order.
    public var hostTransport: SIDHostTransport
    /// True once a host transport without loop has run off its range. The
    /// exported player never ends.
    public private(set) var isFinished = false

    public init(program: SIDCompiledProgram, hostTransport: SIDHostTransport = SIDHostTransport(), startRow: Int = 0) {
        self.program = program
        self.hostTransport = hostTransport
        self.speed = Int(program.speed)
        guard !program.orders.isEmpty else { return }
        order = firstOrder
        row = min(max(0, startRow), program.patterns[program.orders[order].pattern].rowCount - 1)
        // Starting inside a pattern keeps its groove phase, as on the OCS host.
        rowStreamIndex = row
        recallInstruments(beforeOrder: order, row: row)
    }

    /// The row the next player call plays or continues.
    public var position: (order: Int, row: Int) { (order, row) }

    public func note(ofVoice index: Int) -> SIDVoiceNote? {
        guard voices.indices.contains(index), voices[index].isSounding else { return nil }
        return SIDVoiceNote(
            midiNote: Int(voices[index].midiNote),
            instrumentIndex: program.instruments[Int(voices[index].instrument) - 1].sourceInstrumentIndex,
            gateHeld: voices[index].gateHeld
        )
    }

    /// Plays `cell` on a chip voice at the next player call, as if the row
    /// under the play head had held it. A release that arrives before its
    /// note has played joins that note instead of replacing it, so a key
    /// tapped within one call still sounds.
    public mutating func playHostCell(_ cell: SIDCompiledProgram.Cell, onVoice index: Int) {
        guard hostCells.indices.contains(index), Int(cell.instrument) <= program.instruments.count else { return }
        guard cell.note == SIDCompiledProgram.Cell.noNote, var pending = hostCells[index] else {
            hostCells[index] = cell
            return
        }
        pending.effect = cell.effect
        pending.argument = cell.argument
        hostCells[index] = pending
    }

    /// Swaps the program under the running song after a live edit. Position
    /// and sounding notes carry over where the new tables still hold them.
    public mutating func replaceProgram(_ newProgram: SIDCompiledProgram) {
        program = newProgram
        speed = Int(program.speed)
        guard !program.orders.isEmpty else { return }
        order = min(order, program.orders.count - 1)
        row = min(row, program.patterns[program.orders[order].pattern].rowCount - 1)
        if pendingJumpOrder >= program.orders.count { pendingJumpOrder = -1 }
        if Int(selectedSample) > program.samples.count { selectedSample = 0 }

        for index in voices.indices {
            if Int(voices[index].selectedInstrument) > program.instruments.count {
                voices[index].selectedInstrument = 0
            }
            if let cell = hostCells[index], Int(cell.instrument) > program.instruments.count {
                hostCells[index] = nil
            }
            guard voices[index].isSounding else { continue }
            guard Int(voices[index].instrument) <= program.instruments.count else {
                voices[index] = Voice(selectedInstrument: voices[index].selectedInstrument)
                continue
            }
            let instrument = program.instruments[Int(voices[index].instrument) - 1]
            voices[index].step = min(voices[index].step, UInt8(instrument.steps.count - 1))
            voices[index].stepCalls = 0
            if instrument.vibratoStep == 0 { voices[index].vibratoOffset = 0 }
        }
        if filterOwner >= 0 {
            let owner = voices[filterOwner]
            let stillClaims = owner.isSounding && program.instruments[Int(owner.instrument) - 1].claimsFilter
            if !stillClaims { filterOwner = -1 }
        }
    }

    public mutating func advancePlayerCall(into output: inout SIDPlayerCallBuffer) {
        output.reset()
        guard !program.orders.isEmpty, !isFinished else { return }
        let pattern = program.patterns[program.orders[order].pattern]

        for index in voices.indices { voices[index].triggered = false }
        var filterClaimedNow = false
        if tick == 0 {
            decodeRow(of: pattern, into: &output, filterClaimedNow: &filterClaimedNow)
            rowTicks = program.groove.isEmpty ? speed : Int(program.groove[rowStreamIndex % program.groove.count])
        }
        for index in hostCells.indices {
            guard let cell = hostCells[index] else { continue }
            hostCells[index] = nil
            decodeChipCell(cell, voice: index, into: &output, filterClaimedNow: &filterClaimedNow)
        }
        output.transport.order = order
        output.transport.pattern = program.orders[order].pattern
        output.transport.row = row
        output.transport.tick = tick
        output.transport.rowTicks = rowTicks
        output.transport.pass = pass
        output.transport.hostLoops = hostLoops

        if tick == sampleCutCall { output.transport.sampleCommand = .stop }
        for index in voices.indices {
            runEffect(ofVoice: index, into: &output, filterClaimedNow: &filterClaimedNow)
        }
        for index in voices.indices where voices[index].isSounding && !voices[index].triggered {
            advanceProgram(ofVoice: index)
        }
        if filterOwner >= 0, !filterClaimedNow {
            advanceFilterSweep()
        }

        emitTriggerPreamble(into: &output)
        emitCanonicalWrites(into: &output)
        advanceTransport(rowCount: pattern.rowCount)
    }

    // MARK: Row decoding

    private mutating func decodeRow(
        of pattern: SIDCompiledProgram.Pattern,
        into output: inout SIDPlayerCallBuffer,
        filterClaimedNow: inout Bool
    ) {
        for channel in 0..<SIDVoiceLayout.channelCount {
            let cell = pattern.cell(row: row, channel: channel)
            if channel == SIDVoiceLayout.sampleVoiceChannel {
                decodeSampleCell(cell, into: &output)
            } else {
                latchEffect(of: cell, voice: channel)
                decodeChipCell(cell, voice: channel, into: &output, filterClaimedNow: &filterClaimedNow)
            }
            switch cell.effect {
                case .setSpeed: speed = Int(cell.argument)
                case .positionJump: pendingJumpOrder = Int(cell.argument)
                case .patternBreak: pendingBreakRow = Int(cell.argument)
                default: break
            }
        }
    }

    private mutating func decodeChipCell(
        _ cell: SIDCompiledProgram.Cell,
        voice index: Int,
        into output: inout SIDPlayerCallBuffer,
        filterClaimedNow: inout Bool
    ) {
        if cell.instrument != 0 { voices[index].selectedInstrument = cell.instrument }
        if cell.note != SIDCompiledProgram.Cell.noNote {
            let retargets = cell.effect == .portamento || cell.effect == .legato
            if voices[index].selectedInstrument == 0 {
                output.transport.droppedTriggers &+= 1
            } else if cell.effect == .noteDelay {
                voices[index].delayedNote = cell.note
            } else if retargets, voices[index].isSounding {
                voices[index].midiNote = cell.note - 1
                if cell.effect == .legato {
                    voices[index].pitch = SIDFrequencyTable.pitch(midiNote: Int(cell.note) - 1)
                }
            } else {
                startNote(cell.note - 1, voice: index, into: &output, filterClaimedNow: &filterClaimedNow)
            }
        }
        if cell.effect == .noteOff { release(voice: index) }
    }

    private mutating func startNote(
        _ midiNote: UInt8,
        voice index: Int,
        into output: inout SIDPlayerCallBuffer,
        filterClaimedNow: inout Bool
    ) {
        trigger(voice: index, midiNote: midiNote)
        output.transport.triggeredVoices |= 1 << UInt8(index)
        let instrument = program.instruments[Int(voices[index].instrument) - 1]
        if instrument.claimsFilter {
            filterOwner = index
            filterCutoff = Int(instrument.filterCutoff)
            filterClaimedNow = true
        } else if filterOwner == index {
            // The owning note ended with this trigger.
            filterOwner = -1
        }
    }

    private mutating func release(voice index: Int) {
        voices[index].gateHeld = false
        // A released owner gives the filter back; an older filtered voice
        // does not inherit it.
        if filterOwner == index { filterOwner = -1 }
    }

    // MARK: Pattern effects

    /// Takes the row's effect over for its calls. What the previous row's
    /// effect added to the pitch for the moment ends with that row.
    private mutating func latchEffect(of cell: SIDCompiledProgram.Cell, voice index: Int) {
        // A vibrato that begins starts at the centre; one that carries on
        // from the row before keeps its place, also under a new note.
        if cell.effect == .vibrato, voices[index].effect != .vibrato {
            voices[index].effectVibratoPhase = 0
        }
        voices[index].effect = cell.effect.isVoiceEffect ? cell.effect : .none
        voices[index].effectArgument = cell.argument
        voices[index].delayedNote = 0
        voices[index].arpeggioSemitones = 0
        voices[index].arpeggioPhase = 0
        switch voices[index].effect {
            case .portamento:
                if cell.argument != 0 { voices[index].portamentoRate = cell.argument }
            case .vibrato:
                let memory = voices[index].vibratoMemory
                let speed = cell.argument & 0xf0 != 0 ? cell.argument & 0xf0 : memory & 0xf0
                let depth = cell.argument & 0x0f != 0 ? cell.argument & 0x0f : memory & 0x0f
                voices[index].vibratoMemory = speed | depth
            default:
                break
        }
        if voices[index].effect != .vibrato { voices[index].effectVibratoOffset = 0 }
    }

    private mutating func runEffect(
        ofVoice index: Int,
        into output: inout SIDPlayerCallBuffer,
        filterClaimedNow: inout Bool
    ) {
        let argument = Int(voices[index].effectArgument)
        let rateUnits = SIDEffectScale.pitchUnitsPerRateStep
        switch voices[index].effect {
            case .arpeggio:
                voices[index].arpeggioSemitones = switch voices[index].arpeggioPhase {
                    case 0: 0
                    case 1: argument >> 4
                    default: argument & 0x0f
                }
                voices[index].arpeggioPhase = (voices[index].arpeggioPhase + 1) % 3
            case .slideUp where tick > 0:
                voices[index].pitch = min(program.frequencyTable.maximumPitch, voices[index].pitch + argument * rateUnits)
            case .slideDown where tick > 0:
                voices[index].pitch = max(0, voices[index].pitch - argument * rateUnits)
            case .portamento where tick > 0:
                let target = SIDFrequencyTable.pitch(midiNote: Int(voices[index].midiNote))
                let rate = Int(voices[index].portamentoRate) * rateUnits
                if voices[index].pitch < target {
                    voices[index].pitch = min(target, voices[index].pitch + rate)
                } else {
                    voices[index].pitch = max(target, voices[index].pitch - rate)
                }
            case .vibrato where tick > 0:
                let speed = Int(voices[index].vibratoMemory >> 4)
                let depth = Int(voices[index].vibratoMemory & 0x0f)
                let phase = (voices[index].effectVibratoPhase + speed) % SIDEffectScale.vibratoPhases
                voices[index].effectVibratoPhase = phase
                voices[index].effectVibratoOffset = SIDEffectScale.vibratoTriangle(phase: phase)
                    * depth * SIDEffectScale.pitchUnitsPerVibratoStep
            case .noteCut where tick == argument:
                release(voice: index)
            case .noteDelay where tick == argument && voices[index].delayedNote != 0:
                let note = voices[index].delayedNote - 1
                voices[index].delayedNote = 0
                startNote(note, voice: index, into: &output, filterClaimedNow: &filterClaimedNow)
            default:
                break
        }
    }

    private mutating func decodeSampleCell(_ cell: SIDCompiledProgram.Cell, into output: inout SIDPlayerCallBuffer) {
        if cell.instrument != 0 { selectedSample = cell.instrument }
        sampleCutCall = cell.effect == .noteCut ? Int(cell.argument) : -1
        // A note cut on the row's first call leaves nothing of the note, so
        // the sample is not started for it.
        if cell.note != SIDCompiledProgram.Cell.noNote, sampleCutCall != 0 {
            if selectedSample == 0 {
                output.transport.droppedTriggers &+= 1
            } else {
                output.transport.sampleCommand = .start(sample: selectedSample - 1, midiNote: cell.note - 1)
            }
        }
        if cell.effect == .noteOff { output.transport.sampleCommand = .stop }
    }

    private mutating func trigger(voice index: Int, midiNote: UInt8) {
        voices[index].instrument = voices[index].selectedInstrument
        let instrument = program.instruments[Int(voices[index].instrument) - 1]
        voices[index].midiNote = midiNote
        voices[index].pitch = SIDFrequencyTable.pitch(midiNote: Int(midiNote))
        voices[index].isSounding = true
        voices[index].gateHeld = true
        voices[index].triggered = true
        voices[index].step = 0
        voices[index].stepCalls = 0
        voices[index].pulseWidth = Int(instrument.pulseWidth)
        voices[index].pulseRising = true
        voices[index].vibratoDelay = instrument.vibratoDelay
        // The triangle starts at its centre, so the first leg is half a leg.
        voices[index].vibratoCalls = instrument.vibratoHalfPeriod / 2
        voices[index].vibratoOffset = 0
        voices[index].vibratoRising = true
    }

    // MARK: Instrument programs

    private mutating func advanceProgram(ofVoice index: Int) {
        let instrument = program.instruments[Int(voices[index].instrument) - 1]

        voices[index].stepCalls += 1
        if voices[index].stepCalls >= instrument.callsPerStep {
            voices[index].stepCalls = 0
            let isLast = Int(voices[index].step) == instrument.steps.count - 1
            voices[index].step = isLast ? instrument.loopStart : voices[index].step + 1
        }

        if instrument.pulseSpeed != 0 {
            if voices[index].pulseRising {
                voices[index].pulseWidth += Int(instrument.pulseSpeed)
                if voices[index].pulseWidth >= Int(instrument.pulseMaximum) {
                    voices[index].pulseWidth = Int(instrument.pulseMaximum)
                    voices[index].pulseRising = false
                }
            } else {
                voices[index].pulseWidth -= Int(instrument.pulseSpeed)
                if voices[index].pulseWidth <= Int(instrument.pulseMinimum) {
                    voices[index].pulseWidth = Int(instrument.pulseMinimum)
                    voices[index].pulseRising = true
                }
            }
        }

        guard instrument.vibratoStep != 0 else { return }
        guard voices[index].vibratoDelay == 0 else {
            voices[index].vibratoDelay -= 1
            return
        }
        let step = Int(instrument.vibratoStep)
        voices[index].vibratoOffset += voices[index].vibratoRising ? step : -step
        voices[index].vibratoCalls -= 1
        if voices[index].vibratoCalls == 0 {
            voices[index].vibratoRising.toggle()
            voices[index].vibratoCalls = instrument.vibratoHalfPeriod
        }
    }

    private mutating func advanceFilterSweep() {
        let instrument = program.instruments[Int(voices[filterOwner].instrument) - 1]
        guard instrument.filterSweepSpeed != 0 else { return }
        let target = Int(instrument.filterSweepTarget)
        let speed = Int(instrument.filterSweepSpeed)
        if filterCutoff < target {
            filterCutoff = min(target, filterCutoff + speed)
        } else {
            filterCutoff = max(target, filterCutoff - speed)
        }
    }

    // MARK: Writes

    /// The control value of a sounding voice: its current step, with the
    /// gate cleared once the note is released.
    private func control(ofVoice index: Int, instrument: SIDCompiledProgram.Instrument) -> UInt8 {
        let control = instrument.steps[Int(voices[index].step)].control
        return voices[index].gateHeld ? control : control & ~SIDRegister.gateBit
    }

    /// Writes that precede the canonical group for freshly triggered voices,
    /// in voice order. With hard restart they reset the envelope under the
    /// test bit and the canonical group follows after the contract's gap;
    /// without it they only drop the gate so the envelope sees a new edge.
    private func emitTriggerPreamble(into output: inout SIDPlayerCallBuffer) {
        for index in voices.indices where voices[index].triggered {
            let base = UInt8(index) * SIDRegister.voiceStride
            switch program.hardRestart {
                case .short300:
                    output.append(base + SIDRegister.attackDecay, 0)
                    output.append(base + SIDRegister.sustainRelease, 0)
                    output.append(base + SIDRegister.control, SIDRegister.testBit)
                case .off:
                    let instrument = program.instruments[Int(voices[index].instrument) - 1]
                    output.append(base + SIDRegister.control, instrument.steps[0].control & ~SIDRegister.gateBit)
            }
        }
    }

    /// Every register of every voice, then the shared filter and volume
    /// registers, in one fixed order on every call. The control register
    /// comes last within a voice so the gate opens on a complete voice state.
    private mutating func emitCanonicalWrites(into output: inout SIDPlayerCallBuffer) {
        var gap: UInt16 = 0
        if program.hardRestart == .short300, !output.writes.isEmpty {
            gap = UInt16(SIDHardRestartMode.short300GapCycles)
        }
        var routing: UInt8 = 0

        for index in voices.indices {
            let base = UInt8(index) * SIDRegister.voiceStride
            guard voices[index].isSounding else {
                output.append(base + SIDRegister.frequencyLow, 0, delayCyclesBefore: gap)
                gap = 0
                output.append(base + SIDRegister.frequencyHigh, 0)
                output.append(base + SIDRegister.pulseWidthLow, 0)
                output.append(base + SIDRegister.pulseWidthHigh, 0)
                output.append(base + SIDRegister.attackDecay, 0)
                output.append(base + SIDRegister.sustainRelease, 0)
                output.append(base + SIDRegister.control, 0)
                continue
            }
            let instrument = program.instruments[Int(voices[index].instrument) - 1]
            let step = instrument.steps[Int(voices[index].step)]
            // An absolute step is a fixed pitch: it ignores the note and
            // with it whatever slides and arpeggios did to the note.
            let stepPitch = step.isAbsolute
                ? SIDFrequencyTable.pitch(midiNote: Int(step.pitch))
                : voices[index].pitch
                    + SIDFrequencyTable.pitch(midiNote: Int(step.pitch) + voices[index].arpeggioSemitones)
            let pitch = stepPitch + voices[index].vibratoOffset + voices[index].effectVibratoOffset
            let frequency = program.frequencyTable.frequency(forPitch: pitch)
            let pulseWidth = voices[index].pulseWidth
            output.transport.soundingVoices += 1
            if voices[index].triggered || pitch != voices[index].writtenPitch || voices[index].step != voices[index].writtenStep {
                output.transport.recomputedVoices += 1
                let bend = voices[index].vibratoOffset + voices[index].effectVibratoOffset
                let fraction = step.isAbsolute ? 0 : voices[index].pitch % SIDFrequencyTable.unitsPerSemitone
                if bend != 0 || fraction != 0 {
                    output.transport.bentVoices += 1
                    output.transport.bentOctaveShifts += UInt8(program.frequencyTable.octaveShifts(forPitch: pitch))
                }
            }
            voices[index].writtenPitch = pitch
            voices[index].writtenStep = voices[index].step
            if instrument.filterRouted { routing |= 1 << UInt8(index) }

            output.append(base + SIDRegister.frequencyLow, UInt8(truncatingIfNeeded: frequency), delayCyclesBefore: gap)
            gap = 0
            output.append(base + SIDRegister.frequencyHigh, UInt8(truncatingIfNeeded: frequency >> 8))
            output.append(base + SIDRegister.pulseWidthLow, UInt8(truncatingIfNeeded: pulseWidth))
            output.append(base + SIDRegister.pulseWidthHigh, UInt8(truncatingIfNeeded: pulseWidth >> 8))
            output.append(base + SIDRegister.attackDecay, instrument.attackDecay)
            output.append(base + SIDRegister.sustainRelease, instrument.sustainRelease)
            output.append(base + SIDRegister.control, control(ofVoice: index, instrument: instrument))
        }

        let cutoff: Int
        let resonance: UInt8
        let mode: UInt8
        if filterOwner >= 0 {
            let instrument = program.instruments[Int(voices[filterOwner].instrument) - 1]
            cutoff = filterCutoff
            resonance = instrument.filterResonance
            mode = instrument.filterMode
        } else {
            cutoff = Int(program.idleFilterCutoff)
            resonance = program.idleFilterResonance
            mode = program.idleFilterMode
        }
        output.append(SIDRegister.filterCutoffLow, UInt8(truncatingIfNeeded: cutoff & 0x07))
        output.append(SIDRegister.filterCutoffHigh, UInt8(truncatingIfNeeded: cutoff >> 3))
        output.append(SIDRegister.filterResonanceRouting, (resonance << 4) | routing)
        output.append(SIDRegister.filterModeVolume, mode | program.masterVolume)
    }

    // MARK: Transport

    private mutating func advanceTransport(rowCount: Int) {
        tick += 1
        guard tick >= rowTicks else { return }
        tick = 0
        rowStreamIndex += 1

        let jumpOrder = pendingJumpOrder
        let breakRow = pendingBreakRow
        pendingJumpOrder = -1
        pendingBreakRow = -1

        if jumpOrder >= 0 {
            // A jump to the current or an earlier order closes a pass, just
            // like running off the end of the arrangement.
            if jumpOrder <= order { pass += 1 }
            leaveOrder(for: jumpOrder, row: max(0, breakRow))
        } else if breakRow >= 0 {
            leaveOrder(for: order + 1, row: breakRow)
        } else if row + 1 < rowCount {
            row += 1
        } else if hostTransport.loopMode == .pattern {
            // The loop stays on whatever order the song is in, so it follows
            // jumps and breaks, as on the OCS host.
            row = 0
            hostLoops += 1
        } else if repeatsDone + 1 < Int(program.orders[order].repeatCount) {
            // Only a pattern that ends on its own is repeated; jumps and
            // breaks leave the slot.
            repeatsDone += 1
            row = 0
        } else {
            leaveOrder(for: order + 1, row: 0)
        }
    }

    private var firstOrder: Int {
        min(max(0, hostTransport.startOrder), program.orders.count - 1)
    }

    private var endOrder: Int {
        min(max(hostTransport.endOrderExclusive ?? program.orders.count, firstOrder + 1), program.orders.count)
    }

    /// Enters `target`, or wraps to the start of the played range when the
    /// target lies behind its end. The row survives the wrap, as it does in
    /// the exported player.
    private mutating func leaveOrder(for target: Int, row: Int) {
        guard target >= endOrder else {
            enter(order: target, row: row)
            return
        }
        guard hostTransport.loopMode == .arrangement else {
            isFinished = true
            return
        }
        pass += 1
        hostLoops += 1
        enter(order: firstOrder, row: row)
    }

    /// Instrument columns ahead of a start position still select instruments,
    /// so a song started in its middle plays the notes that rely on them.
    private mutating func recallInstruments(beforeOrder targetOrder: Int, row targetRow: Int) {
        for index in 0...targetOrder {
            let pattern = program.patterns[program.orders[index].pattern]
            let rowLimit = index == targetOrder ? targetRow : pattern.rowCount
            for row in 0..<rowLimit {
                for channel in 0..<SIDVoiceLayout.channelCount {
                    let instrument = pattern.cell(row: row, channel: channel).instrument
                    guard instrument != 0 else { continue }
                    if channel == SIDVoiceLayout.sampleVoiceChannel {
                        selectedSample = instrument
                    } else {
                        voices[channel].selectedInstrument = instrument
                    }
                }
            }
        }
    }

    private mutating func enter(order newOrder: Int, row newRow: Int) {
        order = newOrder
        repeatsDone = 0
        let rowCount = program.patterns[program.orders[newOrder].pattern].rowCount
        row = min(newRow, rowCount - 1)
    }
}
