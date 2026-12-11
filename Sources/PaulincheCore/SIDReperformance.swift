/// Plays a tune's own notes with imported instruments through the player
/// kernel, so the result can be compared with what the tune wrote: the
/// notes go to the voices and calls the tune had them on.
public enum SIDReperformance {
    public struct Note: Codable, Equatable, Sendable {
        /// The call the note starts on.
        public var frame: Int
        public var voice: Int
        /// Index into the instruments.
        public var instrument: Int
        public var midiNote: Int
        /// The call the key goes up on; nil for a note that ends with the
        /// next one or closes its gate itself.
        public var releaseFrame: Int?

        public init(frame: Int, voice: Int, instrument: Int, midiNote: Int, releaseFrame: Int? = nil) {
            self.frame = frame
            self.voice = voice
            self.instrument = instrument
            self.midiNote = midiNote
            self.releaseFrame = releaseFrame
        }
    }

    /// The song the kernel plays the notes on: the instruments and the
    /// chip, no patterns of its own.
    public static func song(instruments: [SIDInstrument], settings: SIDSongSettings) -> PaulincheSong {
        var song = PaulincheSong(instruments: instruments.map(Instrument.sid), soundTarget: .commodoreSID)
        song.sidSettings = settings
        return song
    }

    /// What the kernel writes for `notes` over `frames` calls; nil when the
    /// instruments do not compile.
    public static func capture(
        notes: [Note],
        instruments: [SIDInstrument],
        settings: SIDSongSettings,
        frames: Int
    ) -> SIDRegisterCapture? {
        let compilation = SIDProgramCompiler.compileAudition(song: song(instruments: instruments, settings: settings))
        guard let program = compilation.program else { return nil }
        var slots: [Int: Int] = [:]
        for (slot, instrument) in program.instruments.enumerated() {
            slots[instrument.sourceInstrumentIndex] = slot
        }
        var cells: [Int: [(voice: Int, cell: SIDCompiledProgram.Cell)]] = [:]
        // Releases first: a note that starts on the call another one ends
        // on must not be released with it.
        for note in notes {
            guard let release = note.releaseFrame else { continue }
            cells[release, default: []].append((note.voice, .hostRelease))
        }
        let highestNote = program.frequencyTable.maximumMIDINote
        for note in notes {
            guard let slot = slots[note.instrument] else { continue }
            let cell = SIDCompiledProgram.Cell.hostNote(
                midiNote: note.midiNote.clamped(to: 0...highestNote), tableIndex: slot
            )
            cells[note.frame, default: []].removeAll { $0.voice == note.voice }
            cells[note.frame, default: []].append((note.voice, cell))
        }

        var kernel = SIDPlayerKernel(program: program)
        var buffer = SIDPlayerCallBuffer()
        var calls: [[SIDRegisterWrite]] = []
        calls.reserveCapacity(frames)
        for frame in 0..<frames {
            for (voice, cell) in cells[frame] ?? [] {
                kernel.playHostCell(cell, onVoice: voice)
            }
            kernel.advancePlayerCall(into: &buffer)
            calls.append(buffer.writes)
        }
        return SIDRegisterCapture(calls: calls)
    }
}
