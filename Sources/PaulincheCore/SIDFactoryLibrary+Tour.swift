extension SIDFactoryLibrary {
    /// A song that plays every factory instrument once, one sixteen-row
    /// pattern each, in library order. It is how the library is heard as a
    /// whole and how all of it passes through the C64 player.
    public static func tourSong() -> PaulincheSong {
        let entries = entries
        let carrier = entries.firstIndex { $0.instrument.name == "Sub Triangle" } ?? 0
        let modulated = entries.firstIndex { $0.instrument.name == "Ring Bell" } ?? 0
        let patterns = entries.enumerated().map { index, entry in
            tourPattern(id: index, entry: entry, instrument: index, carrier: carrier, modulated: modulated)
        }
        return PaulincheSong(
            title: "SID Factory Tour",
            speed: 6,
            orders: patterns.map { OrderEntry(patternID: $0.id) },
            patterns: patterns,
            instruments: entries.map { .sid($0.instrument) },
            soundTarget: .commodoreSID
        )
    }

    private static let tourRows = 16
    private static let tourVoice = 1

    private static func tourPattern(id: Int, entry: Entry, instrument: Int, carrier: Int, modulated: Int) -> Pattern {
        var pattern = Pattern(
            id: id, name: entry.instrument.name, rowCount: tourRows, channelCount: SIDVoiceLayout.channelCount
        )
        func put(_ row: Int, _ midiNote: Int?, voice: Int = tourVoice, instrument: Int? = nil, release: Bool = false) {
            pattern.rows[row].cells[voice] = PatternCell(
                note: midiNote.flatMap(Note.init(midiNote:)),
                instrument: instrument,
                effect: release ? EffectCommand(code: EffectCommand.nativeNoteOffCode) : nil
            )
        }
        // A modulator is heard only through the instrument it works on, so
        // it takes the voice before and a ring instrument plays the notes.
        guard entry.instrument.sequence.opensGate else {
            put(0, 43, voice: tourVoice - 1, instrument: instrument)
            put(8, 50, voice: tourVoice - 1, instrument: instrument)
            for (row, midiNote) in [(0, 60), (4, 64), (8, 67), (12, 72)] {
                put(row, midiNote, instrument: modulated)
            }
            put(tourRows - 1, nil, release: true)
            return pattern
        }
        let notes: [(row: Int, midiNote: Int)] = switch entry.category {
            case .leads, .keys: [(0, 60), (4, 64), (8, 67), (12, 72)]
            case .basses: [(0, 36), (3, 36), (6, 48), (8, 43), (12, 31)]
            case .pads, .chords: [(0, 60), (8, 65)]
            case .drums: entry.instrument.name == "Tom"
                ? [(0, 60), (4, 55), (8, 50), (12, 45)]
                : [(0, 60), (4, 60), (8, 60), (10, 60), (12, 60)]
            case .effects: [(0, 60), (8, 67)]
        }
        for (row, midiNote) in notes {
            put(row, midiNote, instrument: instrument)
        }
        put(tourRows - 1, nil, release: true)

        // Ring and sync need a tone on the voice before to work on.
        guard entry.instrument.sequence.steps.contains(where: { $0.ring || $0.sync }) else { return pattern }
        put(0, 43, voice: tourVoice - 1, instrument: carrier)
        put(8, 38, voice: tourVoice - 1, instrument: carrier)
        put(tourRows - 1, nil, voice: tourVoice - 1, release: true)
        return pattern
    }
}
