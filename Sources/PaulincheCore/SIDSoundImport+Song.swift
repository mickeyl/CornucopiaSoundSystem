extension SIDSoundImport {
    static let showcaseRows = 16
    static let showcaseSpeed = 6
    private static let showcaseVoice = 1

    /// A song with the imported instruments, most used first, and one
    /// pattern per instrument that plays it once: on the note the tune
    /// played it on most and for as long as the tune held it.
    public func song(title: String) -> PaulincheSong {
        guard !sounds.isEmpty else {
            var empty = PaulincheSong(title: title, instruments: [], soundTarget: .commodoreSID)
            empty.sidSettings = settings
            return addingDigi(to: empty)
        }
        let patterns = sounds.enumerated().map { index, sound in
            var pattern = Pattern(
                id: index,
                name: sound.instrument.name,
                rowCount: Self.showcaseRows,
                channelCount: SIDVoiceLayout.channelCount
            )
            pattern.rows[0].cells[Self.showcaseVoice] = PatternCell(
                note: Note(midiNote: sound.note), instrument: index, effect: nil
            )
            if let heldCalls = sound.heldCalls {
                let row = ((heldCalls + Self.showcaseSpeed - 1) / Self.showcaseSpeed).clamped(to: 1...(Self.showcaseRows - 1))
                pattern.rows[row].cells[Self.showcaseVoice] = PatternCell(
                    note: nil, instrument: nil, effect: EffectCommand(code: EffectCommand.nativeNoteOffCode)
                )
            }
            return pattern
        }
        var song = PaulincheSong(
            title: title,
            speed: Self.showcaseSpeed,
            orders: patterns.map { OrderEntry(patternID: $0.id) },
            patterns: patterns,
            instruments: sounds.map { .sid($0.instrument) },
            soundTarget: .commodoreSID
        )
        song.sidSettings = settings
        return addingDigi(to: song)
    }

    private func addingDigi(to source: PaulincheSong) -> PaulincheSong {
        guard let digi else { return source }
        var song = source
        if source.instruments.isEmpty, !digi.sounds.isEmpty {
            song.patterns = []
            song.orders = []
        }
        for sound in digi.sounds {
            let index = song.instruments.count
            let id = (song.patterns.map(\.id).max() ?? -1) + 1
            var pattern = Pattern(id: id, name: sound.instrument.name, rowCount: Self.showcaseRows,
                                  channelCount: SIDVoiceLayout.channelCount)
            pattern.rows[0].cells[SIDVoiceLayout.sampleVoiceChannel] = PatternCell(
                note: sound.instrument.rootNote, instrument: index)
            song.instruments.append(.sample(sound.instrument))
            song.patterns.append(pattern)
            song.orders.append(OrderEntry(patternID: id))
        }
        return song
    }
}
