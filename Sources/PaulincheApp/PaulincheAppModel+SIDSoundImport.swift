import AppKit
import PaulincheCore
import PaulincheIO
import UniformTypeIdentifiers

extension PaulincheAppModel {
    /// File menu: records a `.sid` tune in the C64 emulator and opens the
    /// sound lab with instruments fitted to its sounds.
    func importSIDSoundsWithPanel() {
        let panel = NSOpenPanel()
        panel.title = SIDStrings.text("Import SID Sounds or Song")
        if let type = UTType(filenameExtension: "sid") { panel.allowedContentTypes = [type] }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSIDSounds(from: url)
    }

    /// Puts the import into a C64 song first: a song for another target is
    /// closed through the ordinary unsaved-changes decision.
    @discardableResult
    func prepareSIDSoundImportContext() -> Bool {
        guard state.song.soundTarget != .commodoreSID else { return true }
        return closeProjectForSIDSoundImport()
    }

    /// Records the tune and shows what the import found in the sound lab.
    /// The lab opens as soon as the recording starts; the open C64 song does
    /// not change until one of the lab's commands is used.
    func importSIDSounds(from url: URL, song: Int? = nil, seconds: Double = SIDSoundLabSession.defaultSeconds) {
        guard !isImportingSIDSounds, !isImportingModule, prepareSIDSoundImportContext() else { return }
        let name = url.lastPathComponent
        importingSIDSoundsFileName = name
        sidSoundLabFailure = nil
        statusMessage = SIDStrings.text("Recording \(name) in the C64 emulator…")
        stopSIDSoundLabAudition()
        sidSoundLabOpenRequestID = UUID()
        Task { @MainActor in
            // The emulator plays the tune faster than real time, but it
            // still takes seconds.
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try SIDTuneSoundImport(fileURL: url, song: song, seconds: seconds) }
            }.value
            importingSIDSoundsFileName = nil
            switch outcome {
                case let .success(imported):
                    guard (!imported.result.sounds.isEmpty || !(imported.result.digi?.sounds.isEmpty ?? true)) else {
                        failSIDSoundLab(SIDStrings.text("\(name) has no sounds to import"))
                        return
                    }
                    // Neither a sound nor a render of the tune before
                    // outlives it.
                    stopSIDSoundLabAudition()
                    sidSoundLab?.cancelRenders()
                    sidSoundLab = SIDSoundLabSession(fileURL: url, imported: imported, seconds: seconds)
                    sidSoundLabOpenRequestID = UUID()
                    prewarmSIDSoundLabAudition()
                    statusMessage = SIDSoundImportText.summary(of: imported)
                case let .failure(error):
                    failSIDSoundLab(SIDSoundImportText.failure(error, fileName: name))
            }
        }
    }

    /// The arrangement uses every recorded voice, independently of the
    /// instrument selection in the lab.
    func openSIDSoundLabArrangement() {
        guard !isImportingSIDSounds, !isImportingModule, let session = sidSoundLab,
              case let .ready(sketch, _) = session.arrangement else { return }
        sidSoundLabFailure = nil
        stopSIDSoundLabAudition()
        stopInstrumentPreview()
        openImportedSIDSounds(sketch.song, tune: session.imported.title, arrangement: true)
    }

    /// Opens a new C64 song with the sounds chosen in the lab, after the
    /// usual question about unsaved changes.
    func openSIDSoundLabSong() {
        guard let session = sidSoundLab, !session.chosenSounds.isEmpty else { return }
        sidSoundLabFailure = nil
        stopInstrumentPreview()
        guard openImportedSIDSounds(session.song, tune: session.imported.title) else { return }
        statusMessage = SIDStrings.text("Opened \(SIDSoundLabText.soundCount(session.chosenSounds.count)) of \(session.imported.title) as a new song")
    }

    /// Adds the sounds chosen in the lab to the open C64 song as
    /// instruments, one undo step.
    func addSIDSoundLabInstrumentsToSong() {
        guard let session = sidSoundLab,
              !session.chosenSounds.isEmpty,
              state.song.soundTarget == .commodoreSID
        else { return }
        sidSoundLabFailure = nil
        // Adding the same sound twice must not give two instruments one id.
        let instruments = session.chosenSoundInstruments.map { instrument in
            switch instrument {
                case var .sid(copy): copy.id = UUID(); return Instrument.sid(copy)
                case var .sample(copy): copy.id = UUID(); return Instrument.sample(copy)
                case var .wavetable(copy): copy.id = UUID(); return Instrument.wavetable(copy)
            }
        }
        // The import keeps its own sounds within what a song holds, but it
        // does not know what the open song holds already.
        var grown = state.song
        grown.instruments += instruments
        let known = SIDProgramCompiler.compile(song: state.song).errors
        if let refusal = SIDProgramCompiler.compile(song: grown).errors.first(where: { !known.contains($0) }) {
            failSIDSoundLab(SIDStrings.text("The song cannot take these sounds. \(SIDCompileIssueDescription.text(for: refusal))"))
            return
        }
        focusTrackerArea(.instruments)
        execute(.importSampleInstruments, payload: .instruments(instruments))
        statusMessage = SIDStrings.text("Added \(SIDSoundLabText.soundCount(instruments.count)) of \(session.imported.title) to the song")
    }

    private func failSIDSoundLab(_ reason: String) {
        sidSoundLabFailure = reason
        statusMessage = reason
    }
}
