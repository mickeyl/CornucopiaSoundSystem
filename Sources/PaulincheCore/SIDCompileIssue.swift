/// One finding of the SID compiler. Errors block compilation; warnings state
/// a limitation the song still compiles with. Nothing unsupported is ever
/// dropped without one of these.
public struct SIDCompileIssue: Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        case warning
        case error
    }

    public enum InstrumentField: String, Equatable, Sendable {
        case adsr
        case pulseWidth
        case pulseTable
        case vibrato
        case fineTune
        case filterProgram
        case sequence
    }

    public enum Kind: Equatable, Sendable {
        case notASIDSong
        case wrongChannelCount(Int)
        case emptyArrangement
        case missingPattern(patternID: Int)
        case tooManyOrders(Int)
        case tooManyPatterns(Int)
        case tooManyInstruments(Int)
        /// The player addresses a row with one byte.
        case patternRowCountOutOfRange(patternID: Int, rowCount: Int)
        case repeatCountOutOfRange(Int)
        case speedOutOfRange(Int)
        case grooveStepOutOfRange(Int)
        /// An instrument kind a SID song cannot hold.
        case foreignInstrument(instrumentIndex: Int)
        case instrumentValueOutOfRange(instrumentIndex: Int, field: InstrumentField)
        case missingInstrument(reference: Int)
        /// A sample on a chip voice or a chip instrument on the sample voice.
        case instrumentOnWrongVoice(instrumentIndex: Int)
        case noteOutOfRange(midiNote: Int)
        /// SID voices have no volume register.
        case volumeColumn
        case unsupportedEffect(code: String, argument: UInt8)
        /// `Fxx` at or above `$20` asks for a tempo the frame-locked player
        /// does not have.
        case tempoEffect(argument: UInt8)
        case jumpBeyondArrangement(order: Int)
        case noiseCombinedWithWaveform(instrumentIndex: Int, step: Int)
        /// Ring modulation replaces the triangle's fold; no other waveform
        /// hears it.
        case ringWithoutTriangle(instrumentIndex: Int, step: Int)
        /// The player addresses a table segment with one byte, across all
        /// instruments of the song.
        case tooManyTableSegments(table: ModulationTable, count: Int)
        /// The sample voice clocks its values out no faster than two
        /// semitones above a sample's root note and has no period for a note
        /// more than three octaves below it.
        case sampleNoteOutOfRange(midiNote: Int)
        /// The packed sample leaves this part of the instrument out.
        case sampleFeatureIgnored(instrumentIndex: Int, feature: SampleFeature)
        case sampleVoiceQuietOnChipModel(SIDChipModel)
    }

    public enum ModulationTable: Equatable, Sendable {
        case pulse
        case filter
    }

    public enum SampleFeature: Equatable, Sendable {
        case volumeEnvelope
        case variance
    }

    public struct Location: Equatable, Sendable {
        public var patternID: Int
        public var row: Int
        public var channel: Int
    }

    public var kind: Kind
    public var location: Location?

    public init(_ kind: Kind, at location: Location? = nil) {
        self.kind = kind
        self.location = location
    }

    public var severity: Severity {
        switch kind {
            case .noiseCombinedWithWaveform, .ringWithoutTriangle, .sampleFeatureIgnored, .sampleVoiceQuietOnChipModel: .warning
            default: .error
        }
    }
}

public struct SIDCompilation: Equatable, Sendable {
    /// nil whenever `issues` holds an error.
    public var program: SIDCompiledProgram?
    public var issues: [SIDCompileIssue]

    public var errors: [SIDCompileIssue] { issues.filter { $0.severity == .error } }
    public var warnings: [SIDCompileIssue] { issues.filter { $0.severity == .warning } }
}
