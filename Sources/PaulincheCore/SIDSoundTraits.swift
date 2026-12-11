/// What identifies a captured sound apart from the note it was played on:
/// the envelope and, call by call, the control register and the pitch
/// against the sound's own note.
struct SIDSoundTraits: Sendable {
    enum PitchCode: Hashable, Sendable {
        /// Semitones from the sound's first tone.
        case relative(Int)
        /// A MIDI note of its own. Noise is taken as fixed: players give
        /// their drum steps frequencies, not intervals.
        case absolute(Int)
    }

    struct Code: Hashable, Sendable {
        /// The control register without the gate, which follows the key
        /// and not the instrument.
        var control: UInt8
        var pitch: PitchCode
    }

    let performance: CapturedSIDPerformance
    let pitchSlides: [SIDReperformance.PitchSlide]
    let legatoNotes: [SIDReperformance.LegatoNote]
    /// Pitch per frame with the tune's tuning taken out; nil where the
    /// voice makes no tone.
    let pitches: [Int?]
    /// The MIDI note of the sound's first tone, which the codes measure
    /// from. The fit decides later which note the sound is played on.
    let note: Int
    let codes: [Code]
    /// The same with noise measured against the note too: what the codes
    /// are when the sound's noise follows the note.
    let relativeCodes: [Code]

    var attackDecay: UInt8 { performance.frames[0].voice.attackDecay }
    var sustainRelease: UInt8 { performance.frames[0].voice.sustainRelease }

    init(performance: CapturedSIDPerformance, tuningOffset: Int, profile: SIDTargetProfile = .c64PAL, pitchSlides: [SIDReperformance.PitchSlide] = [], legatoNotes: [SIDReperformance.LegatoNote] = []) {
        self.performance = performance
        self.pitchSlides = pitchSlides
        self.legatoNotes = legatoNotes
        let root = performance.frames.first.flatMap { SIDPitchMeasure.pitch(frequency: $0.voice.frequency, profile: profile) }
            .map { SIDPitchMeasure.midiNote(ofPitch: $0 - tuningOffset) } ?? 60
        let pitches = performance.frames.enumerated().map { call, frame -> Int? in
            guard frame.voice.isPitched else { return nil }
            let legato = legatoNotes.filter { $0.firstCall <= call }.max { $0.firstCall < $1.firstCall }
            let offset = legato.map { ($0.midiNote - root) * SIDFrequencyTable.unitsPerSemitone } ?? 0
            let slides = pitchSlides.filter { $0.firstCall >= (legato?.firstCall ?? 0) }.reduce(0) { $0 + $1.offset(at: call) }
            return SIDPitchMeasure.pitch(frequency: frame.voice.frequency, profile: profile).map { $0 - tuningOffset - offset - slides }
        }
        self.pitches = pitches
        let notes = zip(performance.frames, pitches).map { frame, pitch -> (note: Int, isNoise: Bool)? in
            pitch.map { (SIDPitchMeasure.midiNote(ofPitch: $0), frame.voice.waveform.contains(.noise)) }
        }
        // The first tone and not the most frequent one: a short note of a
        // sound and a long one begin alike, while what they have most of
        // depends on their length.
        let note = notes.compactMap { $0.flatMap { $0.isNoise ? nil : $0.note } }.first
            ?? notes.compactMap { $0?.note }.first
            ?? 60
        self.note = note

        codes = Self.codes(of: performance, notes: notes, note: note, noiseIsFixed: true)
        relativeCodes = Self.codes(of: performance, notes: notes, note: note, noiseIsFixed: false)
    }

    private static func codes(
        of performance: CapturedSIDPerformance,
        notes: [(note: Int, isNoise: Bool)?],
        note: Int,
        noiseIsFixed: Bool
    ) -> [Code] {
        // A call without a tone takes the pitch of its neighbour, so a test
        // bit or an empty waveform does not look like a change of pitch.
        var pitchCodes = notes.map { entry -> PitchCode? in
            entry.map { $0.isNoise && noiseIsFixed ? .absolute($0.note) : .relative($0.note - note) }
        }
        var last = pitchCodes.compactMap { $0 }.first ?? .relative(0)
        for index in pitchCodes.indices {
            if let code = pitchCodes[index] { last = code } else { pitchCodes[index] = last }
        }
        return zip(performance.frames, pitchCodes).map { frame, pitch in
            Code(control: frame.voice.control & ~SIDRegister.gateBit, pitch: pitch ?? .relative(0))
        }
    }
}
