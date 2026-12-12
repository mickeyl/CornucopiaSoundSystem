import PaulincheCore
import PaulincheEngine
import PaulincheIO

/// What the sound lab says about a tune and its sounds.
enum SIDSoundLabText {
    static func percent(_ share: Double) -> String {
        AppUnitFormatter.integer(Int((share * 100).rounded(.down)), unit: "%")
    }

    /// A part nothing was compared in has no share to show.
    static func percent(of part: SIDFitScore.Part) -> String {
        part.compared == 0 ? "\u{2013}" : percent(part.share)
    }

    static func seconds(ofCalls calls: Int) -> String {
        let seconds = SIDInstrumentPreview.seconds(ofCalls: calls)
        return seconds < 1
            ? AppUnitFormatter.integer(Int((seconds * 1_000).rounded()), unit: "ms")
            : AppUnitFormatter.decimal(seconds, fractionDigits: 1, unit: "s")
    }

    static func credits(of imported: SIDTuneSoundImport) -> String {
        let info = imported.recording.header.info
        return [info.author, info.released]
            .filter { !$0.isEmpty && $0 != SIDFileHeader.unknown }
            .joined(separator: " \u{00B7} ")
    }

    @MainActor
    static func recordingSummary(of session: SIDSoundLabSession) -> String {
        let header = session.imported.recording.header
        let sounds = soundCount(session.soundCount)
        let length = AppUnitFormatter.integer(Int(session.seconds.rounded()), unit: "s")
        let song = "\(session.imported.recording.song)"
        let songs = "\(header.songCount)"
        let chip = session.imported.result.settings.chipModel == .mos6581 ? "6581" : "8580"
        return [SIDStrings.text("\(sounds) in \(length) of subtune \(song) of \(songs)"), chip]
            .joined(separator: " \u{00B7} ")
    }

    static func soundCount(_ count: Int) -> String {
        AppUnitFormatter.integer(count, unit: count == 1 ? SIDStrings.text("sound") : SIDStrings.text("sounds"))
    }

    static func use(of sound: SIDSoundImport.Sound) -> String {
        let notes = AppUnitFormatter.integer(
            sound.occurrences, unit: sound.occurrences == 1 ? SIDStrings.text("note") : SIDStrings.text("notes")
        )
        let note = Note(midiNote: sound.note)?.trackerName ?? "\u{2013}"
        let length = sound.heldCalls.map { SIDStrings.text("held \(seconds(ofCalls: $0))") }
            ?? SIDStrings.text("closes its gate itself")
        return [notes, SIDStrings.text("mostly \(note)"), length].joined(separator: " \u{00B7} ")
    }

    static func remark(_ remark: SIDSoundImport.Remark) -> String {
        switch remark {
            case let .tuning(cents):
                let offset = AppUnitFormatter.integer(abs(cents), unit: SIDStrings.text("cents"))
                return cents < 0
                    ? SIDStrings.text("The tune lies \(offset) below 440\u{202F}Hz. The instruments are tuned to 440\u{202F}Hz, so they sound that much higher than the recording.")
                    : SIDStrings.text("The tune lies \(offset) above 440\u{202F}Hz. The instruments are tuned to 440\u{202F}Hz, so they sound that much lower than the recording.")
            case let .tablesDropped(sounds):
                return SIDStrings.text("A song holds no more table rows, so a table was taken from \(soundCount(sounds)).")
            case .volumeMoves:
                return SIDStrings.text("The tune moves the master volume while it plays, which no instrument does.")
            case let .sequencesTruncated(sounds):
                return SIDStrings.text("Step sequences were truncated in \(soundCount(sounds)).")
            case let .instrumentsDropped(sounds):
                return SIDStrings.text("A song holds no more instruments: \(soundCount(sounds)) left out.")
        }
    }

    /// What a listener should know before comparing the two sides of a
    /// sound.
    static func hints(of sound: SIDSoundImport.Sound) -> [String] {
        var hints: [String] = []
        if sound.hasTruncatedSequence {
            hints.append(sound.instrument.sequence.loopStart == nil
                ? SIDStrings.text("The step sequence does not fit: only its beginning is played, then the last step holds.")
                : SIDStrings.text("The arpeggio loops. Its pitch drift is approximated."))
        }
        if sound.hasFreeFilter {
            hints.append(SIDStrings.text("The filter moves on a course of its own in this tune, so this sound has no filter program."))
        }
        for limit in SIDSoundAudition.limits(of: sound) {
            switch limit {
                case .partnerVoiceMissing:
                    hints.append(SIDStrings.text("Ring modulation or sync takes its partner from the voice before. That voice is silent here, so both sides sound unlike the tune."))
                case .tablesStartOver:
                    hints.append(SIDStrings.text("A table of this instrument carries on across notes. Here it starts over, so the two sides can differ where the tune and the instrument agree."))
            }
        }
        return hints
    }

    static func recordingName(of sound: SIDSoundImport.Sound) -> String {
        SIDStrings.text("\(sound.instrument.name), recording")
    }

    static func instrumentName(of sound: SIDSoundImport.Sound) -> String {
        SIDStrings.text("\(sound.instrument.name), instrument")
    }

    static func tuneRecordingName(of imported: SIDTuneSoundImport) -> String {
        SIDStrings.text("\(imported.title), recording")
    }

    static func tuneImportName(of imported: SIDTuneSoundImport) -> String {
        SIDStrings.text("\(imported.title), instruments")
    }

    @MainActor
    static func chosen(_ session: SIDSoundLabSession) -> String {
        let chosen = "\(session.chosenSounds.count)"
        let all = "\(session.soundCount)"
        return SIDStrings.text("\(chosen) of \(all) chosen")
    }

    static func title(of order: SIDSoundLabSession.Order) -> String {
        switch order {
            case .mostUsed: SIDStrings.text("Most Used")
            case .bestMatch: SIDStrings.text("Best Match")
            case .worstMatch: SIDStrings.text("Worst Match")
        }
    }
}
