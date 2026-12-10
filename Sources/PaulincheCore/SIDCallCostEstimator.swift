/// Estimates what a player call costs the 6510, from the same trace the
/// parity harness compares. The exported player cannot be run on the host, so
/// the estimate counts what makes a call long (a row to decode, notes to
/// trigger, the hard-restart gap, registers that had to be recomputed, pattern
/// effects at work) and weights each with the cycles measured for it in VICE.
public enum SIDCallCostEstimator {
    /// What a call had to do, in the order of `weights`.
    public struct Work: Equatable, Sendable {
        public static let count = 21

        public var values: [Int]

        public init(values: [Int]) {
            precondition(values.count == Self.count)
            self.values = values
        }
    }

    private enum Term: Int {
        case call
        case rowStart
        case plainCells
        case effectCells
        case sampleCell
        case triggers
        case hardRestartGap
        case soundingVoices
        case recomputedVoices
        case pulseChanges
        case filterChange
        case effectVoices
        case arpeggios
        case slides
        case portamentos
        case vibratos
        case cellsAfterEffect
        case effectNotes
        case bentVoices
        case bentOctaveShifts
        case patternEnd
    }

    /// Cycles per unit of `Work`, in the order of `Term`: a least-squares fit
    /// to 11,681 calls of the parity fixtures, the bundled demo songs and the
    /// factory tour, those without samples, measured in VICE. `Docs/sid-call-cost.md` holds the fit and how to
    /// repeat it; refit after any change to the 6510 player.
    static let weights: [Double] = [
        489, 191, 41, 125, 82, 47, 317, 75, 180, 61, 104, 66, -41, 50, 71, 223, 109, 62, 109, 12, 92,
    ]

    /// How far the estimate of a song's most expensive call may lie from the
    /// measured one. Over the songs of the fit it lay between 100 cycles
    /// below and 57 above.
    public static let tolerance = 150

    public static func work(program: SIDCompiledProgram, trace: SIDPlaybackReferenceTrace) -> [Work] {
        var previous: [UInt8: UInt8] = [:]
        var hadEffect = [Bool](repeating: false, count: SIDVoiceLayout.chipVoiceCount)
        return trace.calls.map { call in
            var values = Array(repeating: 0, count: Work.count)
            values[Term.call.rawValue] = 1

            let preamble = call.writes.firstIndex { $0.delayCyclesBefore > 0 }
            if let preamble {
                values[Term.hardRestartGap.rawValue] = 1
                values[Term.triggers.rawValue] = preamble / 3
            } else {
                values[Term.triggers.rawValue] = call.transport.triggeredVoices.nonzeroBitCount
            }

            values[Term.soundingVoices.rawValue] = Int(call.transport.soundingVoices)
            values[Term.recomputedVoices.rawValue] = Int(call.transport.recomputedVoices)
            values[Term.bentVoices.rawValue] = Int(call.transport.bentVoices)
            values[Term.bentOctaveShifts.rawValue] = Int(call.transport.bentOctaveShifts)

            // A pulse width or cutoff that differs from the last call's is a
            // sweep at work. The first call has nothing to differ from.
            var current = previous
            for write in call.writes[(preamble ?? 0)...] { current[write.register] = write.value }
            if !previous.isEmpty {
                for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                    let base = UInt8(voice) * SIDRegister.voiceStride
                    let pulse = [base + SIDRegister.pulseWidthLow, base + SIDRegister.pulseWidthHigh]
                    if pulse.contains(where: { current[$0] != previous[$0] }) { values[Term.pulseChanges.rawValue] += 1 }
                }
                let cutoff = [SIDRegister.filterCutoffLow, SIDRegister.filterCutoffHigh]
                if cutoff.contains(where: { current[$0] != previous[$0] }) { values[Term.filterChange.rawValue] = 1 }
            }
            previous = current

            let transport = call.transport
            guard program.patterns.indices.contains(transport.pattern),
                  transport.row < program.patterns[transport.pattern].rowCount
            else { return Work(values: values) }
            let pattern = program.patterns[transport.pattern]
            let isRowStart = transport.tick == 0
            if isRowStart { values[Term.rowStart.rawValue] = 1 }
            // The call that ends a pattern also finds the next one.
            if transport.row == pattern.rowCount - 1, transport.tick == transport.rowTicks - 1 {
                values[Term.patternEnd.rawValue] = 1
            }
            for voice in 0..<SIDVoiceLayout.chipVoiceCount {
                let cell = pattern.cell(row: transport.row, channel: voice)
                if isRowStart {
                    if cell != .empty {
                        values[(cell.effect.isVoiceEffect ? Term.effectCells : Term.plainCells).rawValue] += 1
                    }
                    // A voice that still holds the last row's effect cannot
                    // take the short way through the row decoding.
                    if hadEffect[voice], !cell.effect.isVoiceEffect { values[Term.cellsAfterEffect.rawValue] += 1 }
                    if cell.effect.isVoiceEffect, cell.note != SIDCompiledProgram.Cell.noNote { values[Term.effectNotes.rawValue] += 1 }
                    hadEffect[voice] = cell.effect.isVoiceEffect
                }
                guard cell.effect.isVoiceEffect else { continue }
                values[Term.effectVoices.rawValue] += 1
                // Slides, portamento and vibrato rest on a row's first call.
                switch cell.effect {
                    case .arpeggio: values[Term.arpeggios.rawValue] += 1
                    case .slideUp, .slideDown: values[Term.slides.rawValue] += isRowStart ? 0 : 1
                    case .portamento: values[Term.portamentos.rawValue] += isRowStart ? 0 : 1
                    case .vibrato: values[Term.vibratos.rawValue] += isRowStart ? 0 : 1
                    default: break
                }
            }
            if isRowStart, pattern.cell(row: transport.row, channel: SIDVoiceLayout.sampleVoiceChannel) != .empty {
                values[Term.sampleCell.rawValue] = 1
            }
            return Work(values: values)
        }
    }

    /// Estimated cycles of every call of the trace. The time the sample
    /// voice's interrupts take out of a call is not in it; see
    /// `SIDSampleVoice.callStretch(period:)`.
    public static func estimate(program: SIDCompiledProgram, trace: SIDPlaybackReferenceTrace) -> [Int] {
        zip(work(program: program, trace: trace), trace.calls).map { work, call in
            let cycles = zip(work.values, weights).reduce(0.0) { $0 + Double($1.0) * $1.1 }
            return Int(cycles.rounded()) + sampleVoiceCycles(program: program, transport: call.transport)
        }
    }

    /// What the sample voice adds to a call of the frame player in a song
    /// with samples. These are counted from the player's code, not fitted:
    /// a call measured while a sample plays is longer by the interrupts in
    /// it, which says nothing about the frame player.
    private static func sampleVoiceCycles(program: SIDCompiledProgram, transport: SIDCallTransport) -> Int {
        guard !program.samples.isEmpty else { return 0 }
        var cycles = SampleVoiceCycles.everyCall
        if transport.tick == 0 { cycles += SampleVoiceCycles.rowStart }
        switch transport.sampleCommand {
            case .none: break
            case .start: cycles += SampleVoiceCycles.start
            case .stop: cycles += SampleVoiceCycles.stop
        }
        return cycles
    }

    private enum SampleVoiceCycles {
        /// The look for a note cut and the volume register's shadow.
        static let everyCall = 55
        /// The sample voice's cell, looked at even when it is empty.
        static let rowStart = 55
        /// On top of what a cell on the sample voice costs in any song.
        static let start = 85
        /// A stop takes the short way through the cell: less than the
        /// fitted weight of a cell on the sample voice, which in a song
        /// without samples is always one of the song's effects.
        static let stop = -50
    }
}
