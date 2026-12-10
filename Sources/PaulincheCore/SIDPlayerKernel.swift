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
        var midiNote: UInt8 = 0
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
    }

    private let program: SIDCompiledProgram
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

    public init(program: SIDCompiledProgram) {
        self.program = program
        self.speed = Int(program.speed)
    }

    public mutating func advancePlayerCall(into output: inout SIDPlayerCallBuffer) {
        output.reset()
        guard !program.orders.isEmpty else { return }
        let pattern = program.patterns[program.orders[order].pattern]

        for index in voices.indices { voices[index].triggered = false }
        var filterClaimedNow = false
        if tick == 0 {
            decodeRow(of: pattern, into: &output, filterClaimedNow: &filterClaimedNow)
            rowTicks = program.groove.isEmpty ? speed : Int(program.groove[rowStreamIndex % program.groove.count])
        }
        output.transport.order = order
        output.transport.pattern = program.orders[order].pattern
        output.transport.row = row
        output.transport.tick = tick
        output.transport.rowTicks = rowTicks
        output.transport.pass = pass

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
                decodeChipCell(cell, voice: channel, into: &output, filterClaimedNow: &filterClaimedNow)
            }
            switch cell.effect {
                case .setSpeed: speed = Int(cell.argument)
                case .positionJump: pendingJumpOrder = Int(cell.argument)
                case .patternBreak: pendingBreakRow = Int(cell.argument)
                case .none, .noteOff: break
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
            if voices[index].selectedInstrument == 0 {
                output.transport.droppedTriggers &+= 1
            } else {
                trigger(voice: index, midiNote: cell.note - 1)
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
        }
        if cell.effect == .noteOff {
            voices[index].gateHeld = false
            // A released owner gives the filter back; an older filtered
            // voice does not inherit it.
            if filterOwner == index { filterOwner = -1 }
        }
    }

    private mutating func decodeSampleCell(_ cell: SIDCompiledProgram.Cell, into output: inout SIDPlayerCallBuffer) {
        if cell.instrument != 0 { selectedSample = cell.instrument }
        if cell.note != SIDCompiledProgram.Cell.noNote {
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
    private func emitCanonicalWrites(into output: inout SIDPlayerCallBuffer) {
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
            let note = step.isAbsolute ? Int(step.pitch) : Int(voices[index].midiNote) + Int(step.pitch)
            let pitch = SIDFrequencyTable.pitch(midiNote: note) + voices[index].vibratoOffset
            let frequency = program.frequencyTable.frequency(forPitch: pitch)
            let pulseWidth = voices[index].pulseWidth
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
            enter(order: jumpOrder, row: max(0, breakRow))
        } else if breakRow >= 0 {
            enterNextOrder(row: breakRow)
        } else if row + 1 < rowCount {
            row += 1
        } else if repeatsDone + 1 < Int(program.orders[order].repeatCount) {
            // Only a pattern that ends on its own is repeated; jumps and
            // breaks leave the slot.
            repeatsDone += 1
            row = 0
        } else {
            enterNextOrder(row: 0)
        }
    }

    private mutating func enterNextOrder(row: Int) {
        let next = order + 1
        if next >= program.orders.count { pass += 1 }
        enter(order: next >= program.orders.count ? 0 : next, row: row)
    }

    private mutating func enter(order newOrder: Int, row newRow: Int) {
        order = newOrder
        repeatsDone = 0
        let rowCount = program.patterns[program.orders[newOrder].pattern].rowCount
        row = min(newRow, rowCount - 1)
    }
}
