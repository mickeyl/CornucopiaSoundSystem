import PaulincheCore
import PaulincheIO

/// What the app says about a sound import.
enum SIDSoundImportText {
    static func summary(of imported: SIDTuneSoundImport) -> String {
        let sounds = AppUnitFormatter.integer(imported.result.sounds.count + (imported.result.digi?.sounds.count ?? 0), unit: SIDStrings.text("sounds"))
        let share = AppUnitFormatter.integer(Int((imported.result.score.voice.share * 100).rounded(.down)), unit: "%")
        return SIDStrings.text(
            "Imported \(sounds) of \(imported.title): the instruments repeat \(share) of what its player wrote"
        )
    }

    static func failure(_ error: Error, fileName: String) -> String {
        guard let error = error as? SIDTuneRecorder.RecordingError else {
            return SIDStrings.text("Sound import failed: \("\(error)")")
        }
        return switch error {
            case .notASIDFile:
                SIDStrings.text("\(fileName) is not a SID file")
            case .moreThanOneChip, .refused(.secondChip):
                SIDStrings.text("\(fileName) needs more than one SID chip, which a song here does not have")
            case .emulatorMissing:
                SIDStrings.text("vsid was not found. It comes with VICE (brew install vice).")
            case .emulatorWroteNothing, .refused(.noWrites):
                SIDStrings.text("The C64 emulator recorded nothing of \(fileName)")
            case .refused(.notOneCallPerFrame):
                SIDStrings.text(
                    "\(fileName) is not called once per frame: it has a rate of its own, runs several times per frame or plays samples. Such tunes cannot be imported yet."
                )
        }
    }
}
