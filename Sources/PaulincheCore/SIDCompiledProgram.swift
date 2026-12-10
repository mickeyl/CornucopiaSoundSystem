/// What a SID song compiles to: flat numeric tables close to what the 6510
/// player reads. The host kernel executes exactly this; nothing downstream
/// looks at the editable song again.
public struct SIDCompiledProgram: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        /// Control-register value while the note is held: waveform, ring,
        /// sync and gate bits.
        public var control: UInt8
        public var isAbsolute: Bool
        /// MIDI note when absolute, else semitones relative to the note.
        public var pitch: Int8
    }

    public struct Instrument: Equatable, Sendable {
        /// Index into the song's instrument list; the host reports playing
        /// notes with it. The 6510 player never sees it.
        public var sourceInstrumentIndex: Int
        public var attackDecay: UInt8
        public var sustainRelease: UInt8
        public var pulseWidth: UInt16
        /// 0 disables the sweep.
        public var pulseSpeed: UInt8
        public var pulseMinimum: UInt16
        public var pulseMaximum: UInt16
        /// 0 disables the vibrato.
        public var vibratoStep: UInt8
        public var vibratoDelay: UInt8
        public var vibratoHalfPeriod: UInt8
        public var filterRouted: Bool
        public var claimsFilter: Bool
        public var filterCutoff: UInt16
        public var filterResonance: UInt8
        public var filterMode: UInt8
        /// 0 disables the filter sweep.
        public var filterSweepSpeed: UInt8
        public var filterSweepTarget: UInt16
        public var steps: [Step]
        /// Step that follows the last one; the last index itself holds it.
        public var loopStart: UInt8
        public var callsPerStep: UInt8
    }

    /// A sample of the sample voice. Phase 8 adds the packed 4-bit data; until
    /// then the table only fixes the indices cells refer to.
    public struct Sample: Equatable, Sendable {
        public var sourceInstrumentIndex: Int
        public var name: String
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
}
