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
        public var pitchSlides: [PitchSlide]?
        public var legatoNotes: [LegatoNote]?

        public init(frame: Int, voice: Int, instrument: Int, midiNote: Int, releaseFrame: Int? = nil, pitchSlides: [PitchSlide]? = nil, legatoNotes: [LegatoNote]? = nil) {
            self.frame = frame
            self.voice = voice
            self.instrument = instrument
            self.midiNote = midiNote
            self.releaseFrame = releaseFrame
            self.pitchSlides = pitchSlides
            self.legatoNotes = legatoNotes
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
        frames: Int,
        experimentalPitchCurves: [Int: SIDPitchCurve] = [:],
        experimentalEnvelopes: [Int: [SIDEnvelopeChange]] = [:]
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
        var slides: [Int: [Int: Int]] = [:]
        var legatos: [Int: [(voice: Int, cell: SIDCompiledProgram.Cell)]] = [:]
        for note in notes {
            guard slots[note.instrument] != nil, (0..<SIDVoiceLayout.chipVoiceCount).contains(note.voice),
                  note.frame >= 0, note.frame < frames else { continue }
            let end = min(frames, note.releaseFrame ?? frames,
                          notes.filter { $0.voice == note.voice && $0.frame > note.frame }.map(\.frame).min() ?? frames)
            for change in note.legatoNotes ?? [] where change.firstCall > 0 && change.firstCall < end - note.frame {
                legatos[note.frame + change.firstCall, default: []].append((note.voice, .init(
                    note: UInt8(clamping: change.midiNote.clamped(to: 0...program.frequencyTable.maximumMIDINote) + 1),
                    instrument: 0, effect: .legato, argument: 0
                )))
            }
        }
        var offsets: [Int: [Int: Int]] = [:]
        // A released chord can still change its pitch. The host-cell mailbox
        // holds one cell, so sending Lxx beside note-off would replace note-off.
        // Use the existing finite pitch offset hook after release instead;
        // the gate, envelope and sequence remain untouched.
        for note in notes {
            guard let release = note.releaseFrame, let changes = note.legatoNotes,
                  changes.contains(where: { $0.continuesAfterRelease == true }) else { continue }
            let end = min(frames, notes.filter { $0.voice == note.voice && $0.frame > note.frame }.map(\.frame).min() ?? frames)
            guard release >= note.frame, release < end else { continue }
            let base = changes.filter { $0.firstCall < release - note.frame }.max { $0.firstCall < $1.firstCall }?.midiNote ?? note.midiNote
            for frame in release..<end {
                let target = changes.filter { $0.continuesAfterRelease == true && $0.firstCall <= frame - note.frame }
                    .max { $0.firstCall < $1.firstCall }?.midiNote ?? base
                offsets[frame, default: [:]][note.voice] = (target - base) * SIDFrequencyTable.unitsPerSemitone
            }
        }
        var envelopes: [Int: [Int: SIDEnvelopeChange]] = [:]
        for (index, changes) in experimentalEnvelopes {
            guard notes.indices.contains(index) else { continue }
            let note = notes[index]
            guard note.frame >= 0, note.frame < frames, slots[note.instrument] != nil,
                  (0..<SIDVoiceLayout.chipVoiceCount).contains(note.voice) else { continue }
            let end = min(frames, notes.filter { $0.voice == note.voice && $0.frame > note.frame }.map(\.frame).min() ?? frames)
            let changes = changes.filter { $0.firstCall >= 0 }.sorted { $0.firstCall < $1.firstCall }
            var changeIndex = 0
            var state: SIDEnvelopeChange?
            for frame in note.frame..<end {
                while changeIndex < changes.count, changes[changeIndex].firstCall <= frame - note.frame {
                    state = changes[changeIndex]
                    changeIndex += 1
                }
                if let state { envelopes[frame, default: [:]][note.voice] = state }
            }
        }
        // Keys are note indices, deliberately outside persisted Note data.
        // Instrument curves continue through release, up to the next onset.
        for (index, curve) in experimentalPitchCurves {
            guard notes.indices.contains(index) else { continue }
            let note = notes[index]
            guard note.frame >= 0, note.frame < frames, slots[note.instrument] != nil,
                  (0..<SIDVoiceLayout.chipVoiceCount).contains(note.voice) else { continue }
            let end = min(frames, notes.filter { $0.voice == note.voice && $0.frame > note.frame }.map(\.frame).min() ?? frames)
            for frame in note.frame..<end {
                offsets[frame, default: [:]][note.voice] = curve.offset(at: frame - note.frame)
            }
        }
        for note in notes {
            guard slots[note.instrument] != nil, (0..<SIDVoiceLayout.chipVoiceCount).contains(note.voice) else { continue }
            guard let pitchSlides = note.pitchSlides, !pitchSlides.isEmpty else { continue }
            let nextOnset = notes.filter { $0.voice == note.voice && $0.frame > note.frame }.map(\.frame).min()
            for slide in pitchSlides {
                guard slide.firstCall >= 0, slide.calls > 0 else { continue }
                let start = note.frame.addingReportingOverflow(slide.firstCall)
                guard !start.overflow, start.partialValue >= 0, start.partialValue < frames else { continue }
                let end = min(frames - start.partialValue, slide.calls)
                for offset in 0..<end {
                    let frame = start.partialValue + offset
                    if let release = note.releaseFrame, frame >= release { break }
                    // A later onset on this voice takes over even if a
                    // caller gave the earlier note an overlong gesture.
                    if let nextOnset, frame >= nextOnset { break }
                    if (note.legatoNotes ?? []).contains(where: { $0.firstCall > slide.firstCall && frame - note.frame >= $0.firstCall }) { break }
                    if offset % (slide.stride ?? 1).clamped(to: 1...16) == 0 {
                        slides[frame, default: [:]][note.voice] = slide.rate
                    }
                }
            }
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
            for (voice, cell) in legatos[frame] ?? [] where !(cells[frame] ?? []).contains(where: { $0.voice == voice }) {
                kernel.playHostCell(cell, onVoice: voice)
            }
            for (voice, rate) in slides[frame] ?? [:] {
                kernel.slideHostPitch(rate: rate, onVoice: voice)
            }
            for (voice, units) in offsets[frame] ?? [:] {
                kernel.offsetHostPitch(units: units, onVoice: voice)
            }
            for (voice, state) in envelopes[frame] ?? [:] {
                kernel.setHostEnvelope(state, onVoice: voice)
            }
            kernel.advancePlayerCall(into: &buffer)
            calls.append(buffer.writes)
        }
        return SIDRegisterCapture(calls: calls)
    }
}
