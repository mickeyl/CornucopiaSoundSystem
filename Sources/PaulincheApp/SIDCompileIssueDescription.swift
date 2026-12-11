import Foundation
import PaulincheCore

/// Says in the user's words why a SID song does not compile, and where.
enum SIDCompileIssueDescription {
    static func text(for issue: SIDCompileIssue) -> String {
        guard let location = issue.location else { return message(for: issue.kind) }
        let place = String(
            localized: "Pattern \(location.patternID), row \(location.row), channel \(location.channel + 1)",
            table: "SID",
            bundle: .module
        )
        return "\(place): \(message(for: issue.kind))"
    }

    /// One line for a status display: the first error and how many follow.
    static func summary(of issues: [SIDCompileIssue]) -> String {
        guard let first = issues.first else { return "" }
        let text = text(for: first)
        guard issues.count > 1 else { return text }
        return String(localized: "\(text) (\(issues.count - 1) more)", table: "SID", bundle: .module)
    }

    private static func message(for kind: SIDCompileIssue.Kind) -> String {
        switch kind {
            case .notASIDSong:
                String(localized: "This is not a SID song.", table: "SID", bundle: .module)
            case let .wrongChannelCount(count):
                String(localized: "A SID song has four channels; this one has \(count).", table: "SID", bundle: .module)
            case .emptyArrangement:
                String(localized: "The arrangement is empty.", table: "SID", bundle: .module)
            case let .missingPattern(patternID):
                String(localized: "The arrangement uses pattern \(patternID), which does not exist.", table: "SID", bundle: .module)
            case let .tooManyOrders(count):
                String(localized: "The arrangement has \(count) positions; the player takes 255.", table: "SID", bundle: .module)
            case let .tooManyPatterns(count):
                String(localized: "The arrangement uses \(count) patterns; the player takes 255.", table: "SID", bundle: .module)
            case let .tooManyInstruments(count):
                String(localized: "The song has \(count) instruments of one kind; the player takes 255.", table: "SID", bundle: .module)
            case let .patternRowCountOutOfRange(patternID, rowCount):
                String(localized: "Pattern \(patternID): its row count of \(rowCount) is outside 1 to 256.", table: "SID", bundle: .module)
            case let .repeatCountOutOfRange(count):
                String(localized: "A position repeats \(count) times; the player takes up to 255.", table: "SID", bundle: .module)
            case let .speedOutOfRange(speed):
                String(localized: "Speed \(speed) is outside 1 to 31.", table: "SID", bundle: .module)
            case let .grooveStepOutOfRange(step):
                String(localized: "Groove value \(step) is outside 1 to 31.", table: "SID", bundle: .module)
            case let .foreignInstrument(index):
                String(localized: "Instrument \(index + 1) is a wavetable; a SID song takes SID instruments and samples.", table: "SID", bundle: .module)
            case let .instrumentValueOutOfRange(index, field):
                String(localized: "Instrument \(index + 1): \(name(of: field)) is out of range.", table: "SID", bundle: .module)
            case let .missingInstrument(reference):
                String(localized: "Instrument \(reference + 1) does not exist.", table: "SID", bundle: .module)
            case let .instrumentOnWrongVoice(index):
                String(localized: "Instrument \(index + 1) cannot play on this voice. Chip voices take SID instruments, channel 4 takes samples.", table: "SID", bundle: .module)
            case .noteOutOfRange:
                String(localized: "The note, with the steps of its instrument, leaves the range the player can tune.", table: "SID", bundle: .module)
            case .volumeColumn:
                String(localized: "A SID voice has no volume of its own; the volume column must stay empty.", table: "SID", bundle: .module)
            case let .unsupportedEffect(code, argument):
                String(localized: "Effect \(code)\(hex(argument)) is not available in a SID song.", table: "SID", bundle: .module)
            case let .tempoEffect(argument):
                String(localized: "F\(hex(argument)) sets a tempo; a SID song only knows speed, F01 to F1F.", table: "SID", bundle: .module)
            case let .jumpBeyondArrangement(order):
                String(localized: "The jump leads to position \(order), which does not exist.", table: "SID", bundle: .module)
            case let .noiseCombinedWithWaveform(index, step):
                String(localized: "Instrument \(index + 1), sequence entry \(step + 1): noise together with another waveform can silence the voice.", table: "SID", bundle: .module)
            case let .ringWithoutTriangle(index, step):
                String(localized: "Instrument \(index + 1), sequence entry \(step + 1): ring modulation only acts on the triangle waveform.", table: "SID", bundle: .module)
            case let .tooManyTableSegments(table, count):
                switch table {
                    case .pulse:
                        String(localized: "The pulse tables of all instruments have \(count) segments together; the player takes 255.", table: "SID", bundle: .module)
                    case .filter:
                        String(localized: "The filter tables of all instruments have \(count) segments together; the player takes 255.", table: "SID", bundle: .module)
                }
            case .sampleNoteOutOfRange:
                String(localized: "The note is outside the sample voice’s range: from three octaves below a sample’s root note to two semitones above it.", table: "SID", bundle: .module)
            case let .sampleFeatureIgnored(index, feature):
                String(localized: "Instrument \(index + 1): \(name(of: feature)) has no counterpart on the C64 and is left out.", table: "SID", bundle: .module)
            case .sampleVoiceQuietOnChipModel:
                String(localized: "Samples are very quiet on the 8580.", table: "SID", bundle: .module)
        }
    }

    private static func name(of feature: SIDCompileIssue.SampleFeature) -> String {
        switch feature {
            case .volumeEnvelope: String(localized: "the volume envelope", table: "SID", bundle: .module)
            case .variance: String(localized: "the variance", table: "SID", bundle: .module)
        }
    }

    private static func name(of field: SIDCompileIssue.InstrumentField) -> String {
        switch field {
            case .adsr: String(localized: "the envelope", table: "SID", bundle: .module)
            case .pulseWidth: String(localized: "the pulse width", table: "SID", bundle: .module)
            case .pulseTable: String(localized: "the pulse table", table: "SID", bundle: .module)
            case .vibrato: String(localized: "the vibrato", table: "SID", bundle: .module)
            case .fineTune: String(localized: "the fine tune", table: "SID", bundle: .module)
            case .filterProgram: String(localized: "the filter program", table: "SID", bundle: .module)
            case .sequence: String(localized: "the step sequence", table: "SID", bundle: .module)
        }
    }

    private static func hex(_ value: UInt8) -> String {
        String(format: "%02X", value)
    }
}
