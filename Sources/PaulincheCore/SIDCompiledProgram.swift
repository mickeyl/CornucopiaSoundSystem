/// What a SID song compiles to: flat numeric tables close to what the 6510
/// player reads. The host kernel executes exactly this; nothing downstream
/// looks at the editable song again.
public struct SIDCompiledProgram: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        /// Control-register value while the note is held: waveform, test,
        /// ring, sync and gate bits.
        public var control: UInt8
        public var isAbsolute: Bool
        /// MIDI note when absolute, else semitones relative to the note.
        public var pitch: Int8
    }

    /// One segment of a pulse or filter table as the player reads it. All
    /// instruments of a song share one list per table; row 0 is the rest a
    /// finished or absent table stands on.
    public struct ModulationRow: Hashable, Sendable {
        public static let rest = ModulationRow(calls: 0, value: 0, parameter: 0, next: 0)

        /// Player calls the row adds `value` on; 0 sets `value` in one call.
        public var calls: UInt8
        /// The value to set, or the two's complement of what a call adds.
        public var value: UInt16
        /// For a filter row that sets: resonance in the high nibble, the
        /// mode bits in the low one.
        public var parameter: UInt8
        /// Row that follows; 0 ends the table.
        public var next: UInt8
    }

    /// Whether any instrument is tuned off the note. The player assembles
    /// the addition and carries the tables only then.
    public var hasFineTunes: Bool { instruments.contains { $0.fineTune != 0 } }

    public struct Instrument: Equatable, Sendable {
        /// Index into the song's instrument list; the host reports playing
        /// notes with it. The 6510 player never sees it.
        public var sourceInstrumentIndex: Int
        public var attackDecay: UInt8
        public var sustainRelease: UInt8
        public var pulseWidth: UInt16
        /// First row of the pulse table; 0 for a width that stays.
        public var pulseStart: UInt8
        /// Host only: rows from `pulseStart`, to carry a place in the table
        /// over a live edit.
        public var pulseRowCount: UInt8
        public var pulseContinues: Bool
        /// 0 disables the vibrato.
        public var vibratoStep: UInt8
        public var vibratoDelay: UInt8
        public var vibratoHalfPeriod: UInt8
        /// Where the bend of a note starts and its vibrato swings around,
        /// in 1/256 semitone.
        public var fineTune: Int16
        public var filterRouted: Bool
        public var claimsFilter: Bool
        public var filterCutoff: UInt16
        public var filterResonance: UInt8
        public var filterMode: UInt8
        /// First row of the filter table; 0 for a filter that stays.
        public var filterStart: UInt8
        public var filterRowCount: UInt8
        public var filterContinues: Bool
        public var steps: [Step]
        /// Step that follows the last one; the last index itself holds it.
        public var loopStart: UInt8
        public var callsPerStep: UInt8
    }

    /// A sample of the sample voice, as `SIDSamplePacker` stores it.
    public struct Sample: Equatable, Sendable {
        public var sourceInstrumentIndex: Int
        public var name: String
        /// The note that plays the data at its storage rate.
        public var rootMIDINote: UInt8
        /// 4-bit values, two per byte, the first in the high nibble.
        public var data: [UInt8]
        /// Byte the stream continues at after the last one; nil plays once.
        public var loopStartByte: Int?

        public var valueCount: Int { data.count * 2 }

        public func value(at index: Int) -> UInt8 {
            index & 1 == 0 ? data[index / 2] >> 4 : data[index / 2] & 0x0f
        }
    }

    public struct Cell: Equatable, Sendable {
        public static let noNote: UInt8 = 0
        public static let empty = Cell(note: noNote, instrument: 0, effect: .none, argument: 0)

        /// 0 for none, else MIDI note + 1.
        public var note: UInt8
        /// 0 for none, else index + 1 into the instrument table (channels
        /// 0...2) or the sample table (channel 3).
        public var instrument: UInt8
        public var effect: SIDEffectOpcode
        public var argument: UInt8
    }

    public struct Pattern: Equatable, Sendable {
        public var sourcePatternID: Int
        public var rowCount: Int
        /// Row-major, `SIDVoiceLayout.channelCount` cells per row.
        public var cells: [Cell]

        public func cell(row: Int, channel: Int) -> Cell {
            cells[row * SIDVoiceLayout.channelCount + channel]
        }
    }

    public struct Order: Equatable, Sendable {
        public var pattern: Int
        public var repeatCount: UInt8
    }

    public var profile: SIDTargetProfile
    public var chipModel: SIDChipModel
    public var masterVolume: UInt8
    public var hardRestart: SIDHardRestartMode
    public var idleFilterCutoff: UInt16
    public var idleFilterResonance: UInt8
    public var idleFilterMode: UInt8
    public var frequencyTable: SIDFrequencyTable
    public var speed: UInt8
    /// Player calls per row, cycling over the row stream; empty uses `speed`.
    public var groove: [UInt8]
    public var instruments: [Instrument]
    /// Rows of all pulse tables, behind the rest row.
    public var pulseRows: [ModulationRow]
    public var filterRows: [ModulationRow]
    public var samples: [Sample]
    public var patterns: [Pattern]
    public var orders: [Order]
}

/// Effect numbers of the compiled row stream. Only commands with defined
/// target semantics get an opcode; the compiler rejects every other command.
public enum SIDEffectOpcode: UInt8, Equatable, Sendable {
    case none = 0
    /// Player calls per row from this row on, 1...31.
    case setSpeed = 1
    /// Continue at order `argument` after this row.
    case positionJump = 2
    /// Continue at row `argument` of the next order after this row.
    case patternBreak = 3
    /// Clear the gate so the envelope releases.
    case noteOff = 4
    /// Semitones added to the note, cycling over 0, high nibble, low nibble
    /// with every player call of the row.
    case arpeggio = 5
    /// Raise the voice's pitch by `argument` sixteenths of a semitone on
    /// every call of the row after the first.
    case slideUp = 6
    case slideDown = 7
    /// Move the pitch towards the cell's note instead of triggering it, at
    /// `argument` sixteenths of a semitone per call after the first; 0 keeps
    /// the voice's last rate.
    case portamento = 8
    /// Triangle vibrato for the calls of the row after the first: the high
    /// nibble is the speed, the low nibble the depth, 0 keeps the last one.
    case vibrato = 9
    /// Clear the gate on call `argument` of the row.
    case noteCut = 10
    /// Trigger the cell's note on call `argument` of the row; a row that is
    /// shorter drops it.
    case noteDelay = 11
    /// Take over the cell's note without a trigger: gate, envelope and
    /// instrument program run on.
    case legato = 12

    /// Effects a chip voice carries through the calls of its row.
    public var isVoiceEffect: Bool { rawValue >= Self.arpeggio.rawValue }
}

/// The numbers of the pattern effects, shared by the host kernel and the 6510
/// player.
public enum SIDEffectScale {
    /// Slide and portamento arguments count sixteenths of a semitone, which
    /// is the resolution of the frequency table.
    public static let pitchUnitsPerRateStep = SIDFrequencyTable.unitsPerSemitone / 16
    public static let vibratoPhases = 64
    /// The triangle's peak is 16 phase steps; a depth of 1 peaks at an
    /// eighth of a semitone.
    public static let pitchUnitsPerVibratoStep = 2

    /// Position on the vibrato triangle, -16...16, for a phase of 0...63.
    public static func vibratoTriangle(phase: Int) -> Int {
        switch phase {
            case ..<16: phase
            case ..<48: 32 - phase
            default: phase - 64
        }
    }
}
