/// The chip instruments that come with the app for SID songs: starting
/// points for the usual roles of a C64 tune, each one a plain `SIDInstrument`
/// that the editor shows and changes like any other.
public enum SIDFactoryLibrary {
    public enum Category: String, CaseIterable, Identifiable, Sendable {
        case leads
        case basses
        case keys
        case pads
        case chords
        case drums
        case effects

        public var id: String { rawValue }

        var color: InstrumentColor {
            switch self {
                case .leads: .cyan
                case .basses: .blue
                case .keys: .yellow
                case .pads: .violet
                case .chords: .lime
                case .drums: .red
                case .effects: .magenta
            }
        }
    }

    public struct Entry: Identifiable, Sendable {
        public var category: Category
        public var instrument: SIDInstrument

        /// Names are unique across the library; an instrument's own id is new
        /// on every read so that two insertions never share one.
        public var id: String { instrument.name }
    }

    public static var entries: [Entry] {
        Category.allCases.flatMap(entries(in:))
    }

    public static func entries(in category: Category) -> [Entry] {
        instruments(in: category).map { instrument in
            var colored = instrument
            colored.color = category.color
            return Entry(category: category, instrument: colored)
        }
    }

    public static func instrument(named name: String) -> SIDInstrument? {
        entries.first { $0.instrument.name == name }?.instrument
    }

    private static func instruments(in category: Category) -> [SIDInstrument] {
        switch category {
            case .leads: leads
            case .basses: basses
            case .keys: keys
            case .pads: pads
            case .chords: chords
            case .drums: drums
            case .effects: effects
        }
    }
}

extension SIDStepSequence {
    /// Steps a fixed number of semitones from the tracker note.
    static func relative(_ semitones: [Int], loopStart: Int? = nil, callsPerStep: Int = 1) -> SIDStepSequence {
        SIDStepSequence(
            steps: semitones.map { Step(pitch: .relative(semitones: $0)) },
            loopStart: loopStart,
            callsPerStep: callsPerStep
        )
    }
}

extension SIDStepSequence.Step {
    static func fixed(_ midiNote: Int, _ waveform: SIDWaveformMask? = nil, gate: Bool = true) -> SIDStepSequence.Step {
        SIDStepSequence.Step(waveform: waveform, gate: gate, pitch: .absolute(midiNote: midiNote))
    }

    static func offset(_ semitones: Int, _ waveform: SIDWaveformMask? = nil, gate: Bool = true) -> SIDStepSequence.Step {
        SIDStepSequence.Step(waveform: waveform, gate: gate, pitch: .relative(semitones: semitones))
    }
}
