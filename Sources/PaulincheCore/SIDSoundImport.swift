/// The sounds of a captured tune as instruments of a SID song, each with
/// the measure of how well it repeats what the tune did.
public struct SIDSoundImport: Sendable {
    public struct Sound: Sendable {
        public var instrument: SIDInstrument
        public var score: SIDFitScore
        public var performanceScore: SIDFitScore
        /// Notes of the tune that play it.
        public var occurrences: Int
        /// The MIDI note the tune played it on most.
        public var note: Int
        /// Calls the tune held it, at the median; nil for a sound that
        /// closes its gate itself.
        public var heldCalls: Int?
        /// The longest note with performance slides when there is one,
        /// otherwise the longest captured note.
        public var example: CapturedSIDPerformance
        /// The MIDI note the instrument plays for `example`.
        public var exampleNote: Int
        public var examplePitchSlides: [SIDReperformance.PitchSlide]
        public var exampleLegatoNotes: [SIDReperformance.LegatoNote] = []
        /// The filter moves without regard to this sound's notes, so it
        /// has no filter program.
        public var hasFreeFilter: Bool
        public var hasTruncatedSequence: Bool
    }

    public enum Remark: Equatable, Sendable {
        /// The tune is not tuned to 440 Hz; the instruments are.
        case tuning(cents: Int)
        /// Sounds that lost a table because a song holds no more rows.
        case tablesDropped(sounds: Int)
        /// The tune changes the master volume while it plays.
        case volumeMoves
        case instrumentsDropped(sounds: Int)
        case sequencesTruncated(sounds: Int)
    }

    public static let instrumentLimit = 255
    static let tableRowLimit = 255
    static let staticFilterShare = 0.98

    /// Absolute-time conversion distributes onsets across all PAL
    /// tick phases. A compact grid can use note delays for these.
    public var convertedFromNTSC = false
    public var digi: SIDVolumeDigiImport? = nil
    public var sounds: [Sound]
    /// The tune's notes with the sounds as instruments.
    public var notes: [SIDReperformance.Note]
    var drumResets: [SIDReperformance.Note]
    public var settings: SIDSongSettings
    /// Pitch units the tune lies above equal temperament at 440 Hz.
    public var tuningOffset: Int
    /// All sounds together, without performance slides.
    public var score: SIDFitScore
    public var performanceScore: SIDFitScore
    public var remarks: [Remark]
    public var frameCount: Int

    public init(
        capture: SIDRegisterCapture,
        chipModel: SIDChipModel = .mos6581,
        namePrefix: String = "Sound",
        profile: SIDTargetProfile = .c64PAL,
        recognizesPerformanceSlides: Bool = true
    ) {
        let tuningOffset = SIDPitchMeasure.tuningOffset(of: capture, profile: profile)
        var traits = SIDTraceSegmenter.performances(in: capture).map {
            SIDSoundTraits(performance: $0, tuningOffset: tuningOffset, profile: profile)
        }
        if recognizesPerformanceSlides {
            traits = SIDPerformanceArpeggioFit.normalize(traits, capture: capture, tuningOffset: tuningOffset, profile: profile)
            traits = SIDPerformancePitchFit.normalize(traits, tuningOffset: tuningOffset, profile: profile)
        }
        let groups = SIDSoundGrouping.groups(of: traits)
        var groupOfSound = [Int](repeating: 0, count: traits.count)
        for (id, group) in groups.enumerated() {
            for member in group.members { groupOfSound[member] = id }
        }
        let filterUse = Self.filterUse(in: capture)
        let context = SIDSoundFitter.Context(
            capture: capture, sounds: traits, groupOfSound: groupOfSound, staticFilter: filterUse.staticSetting
        )

        var groupFits = groups.map { group in
            let fit = SIDSoundFitter.fit(group, in: context)
            return SIDSoundFitter.ramp(group, in: context, fit: fit) ?? fit
        }
        SIDFilterRefinement.refine(&groupFits, groups: groups, context: context, idleFilter: filterUse.usualSetting)
        if recognizesPerformanceSlides {
            SIDPerformancePhraseFit.refine(&groupFits, groups: groups, traits: &traits, capture: capture,
                                           tuningOffset: tuningOffset, profile: profile)
        }
        // Groups whose instruments came out equal are one instrument.
        var fitted: [SIDFittedSound] = []
        var members: [[Int]] = []
        for (group, sound) in zip(groups, groupFits) {
            if let same = fitted.firstIndex(where: {
                $0.instrument.isSameSound(as: sound.instrument) && $0.hasProgrammedGate == sound.hasProgrammedGate
            }) {
                members[same] += group.members
                fitted[same].hasTruncatedSequence = fitted[same].hasTruncatedSequence || sound.hasTruncatedSequence
            } else {
                fitted.append(sound)
                members.append(group.members)
            }
        }
        var order = fitted.indices.sorted { (members[$0].count, $1) > (members[$1].count, $0) }
        var remarks: [Remark] = []
        if order.count > Self.instrumentLimit {
            remarks.append(.instrumentsDropped(sounds: order.count - Self.instrumentLimit))
            order = Array(order.prefix(Self.instrumentLimit))
        }
        var instruments = order.enumerated().map { rank, index in
            var instrument = fitted[index].instrument
            instrument.name = "\(namePrefix) \(rank + 1 < 10 ? "0" : "")\(rank + 1)"
            return instrument
        }
        let dropped = Self.keepTablesWithinLimit(&instruments)
        if dropped > 0 { remarks.append(.tablesDropped(sounds: dropped)) }

        var settings = SIDSongSettings(
            chipModel: chipModel,
            masterVolume: capture.prevailingMasterVolume,
            idleFilter: filterUse.usualSetting
        )
        settings = settings.normalized()

        var notes: [SIDReperformance.Note] = []
        var soundOfNote: [Int] = []
        for (rank, index) in order.enumerated() {
            for member in members[index] {
                let performance = traits[member].performance
                let next = member + 1 < traits.count && traits[member + 1].performance.voice == performance.voice
                    ? traits[member + 1].performance.startFrame
                    : capture.frames.count
                let release = performance.startFrame + performance.heldFrames
                notes.append(SIDReperformance.Note(
                    frame: performance.startFrame,
                    voice: performance.voice,
                    instrument: rank,
                    midiNote: traits[member].note + fitted[index].noteShift,
                    releaseFrame: fitted[index].hasProgrammedGate || release >= next ? nil : release,
                    pitchSlides: traits[member].pitchSlides.isEmpty ? nil : traits[member].pitchSlides,
                    legatoNotes: traits[member].legatoNotes.isEmpty ? nil : traits[member].legatoNotes.map {
                        .init(firstCall: $0.firstCall, midiNote: $0.midiNote + fitted[index].noteShift, continuesAfterRelease: $0.continuesAfterRelease == true)
                    }
                ))
                soundOfNote.append(member)
            }
        }

        // The comparison plays without hard restart: it leaves the same
        // registers at the end of a call and adds nothing a tune's own
        // player would have written.
        var comparison = settings
        comparison.hardRestart = .off
        let playedPerformance = SIDReperformance.capture(
            notes: notes, instruments: instruments, settings: comparison, frames: capture.frames.count
        )
        let plainNotes = notes.map { note in
            var plain = note
            plain.pitchSlides = nil
            plain.legatoNotes = nil
            return plain
        }
        let played = notes.contains(where: { $0.pitchSlides != nil || $0.legatoNotes != nil })
            ? SIDReperformance.capture(notes: plainNotes, instruments: instruments, settings: comparison, frames: capture.frames.count)
            : playedPerformance
        var scores = [SIDFitScore](repeating: SIDFitScore(), count: order.count)
        var performanceScores = scores
        if let played {
            for (note, member) in zip(notes, soundOfNote) {
                let performance = traits[member].performance
                let hasProgrammedGate = fitted[order[note.instrument]].hasProgrammedGate
                // A note held longer than a sound is followed has more held
                // calls than frames.
                let compared = hasProgrammedGate
                    ? performance.frames.count
                    : min(performance.heldFrames, performance.frames.count)
                for call in 0..<compared {
                    let frame = played.frames[performance.startFrame + call]
                    if let performed = playedPerformance?.frames[performance.startFrame + call] {
                        performanceScores[note.instrument].count(
                            captured: performance.frames[call], played: performed.voice(performance.voice),
                            playedFilter: performed.filter, playedRouted: performed.isRouted(voice: performance.voice),
                            tuningOffset: tuningOffset, profile: profile
                        )
                    }
                    scores[note.instrument].count(
                        captured: performance.frames[call],
                        played: frame.voice(performance.voice),
                        playedFilter: frame.filter,
                        playedRouted: frame.isRouted(voice: performance.voice),
                        tuningOffset: tuningOffset,
                        profile: profile
                    )
                }
            }
        }

        sounds = order.enumerated().map { rank, index in
            let all = members[index].map { traits[$0] }
            let held = all.map(\.performance.heldFrames).sorted()
            let example = all.max {
                ($0.pitchSlides.isEmpty && $0.legatoNotes.isEmpty ? 0 : 1, $0.performance.frames.count)
                    < ($1.pitchSlides.isEmpty && $1.legatoNotes.isEmpty ? 0 : 1, $1.performance.frames.count)
            }!
            return Sound(
                instrument: instruments[rank],
                score: scores[rank],
                performanceScore: performanceScores[rank],
                occurrences: all.count,
                note: (all.map(\.note).mostFrequent ?? 60) + fitted[index].noteShift,
                heldCalls: fitted[index].hasProgrammedGate ? nil : held[held.count / 2],
                example: example.performance,
                exampleNote: example.note + fitted[index].noteShift,
                examplePitchSlides: example.pitchSlides,
                exampleLegatoNotes: example.legatoNotes.map { .init(firstCall: $0.firstCall, midiNote: $0.midiNote + fitted[index].noteShift, continuesAfterRelease: $0.continuesAfterRelease == true) },
                hasFreeFilter: fitted[index].hasFreeFilter,
                hasTruncatedSequence: fitted[index].hasTruncatedSequence
            )
        }
        self.notes = notes.sorted { ($0.frame, $0.voice) < ($1.frame, $1.voice) }
        drumResets = Self.drumResets(in: capture, notes: self.notes, instruments: instruments)
        self.settings = settings
        self.tuningOffset = tuningOffset
        score = scores.reduce(SIDFitScore(), +)
        performanceScore = performanceScores.reduce(SIDFitScore(), +)
        if abs(tuningOffset) > SIDFitScore.pitchTolerance {
            remarks.append(.tuning(cents: tuningOffset * 100 / SIDFrequencyTable.unitsPerSemitone))
        }
        if filterUse.volumeMoves { remarks.append(.volumeMoves) }
        let truncated = sounds.filter(\.hasTruncatedSequence).count
        if truncated > 0 { remarks.append(.sequencesTruncated(sounds: truncated)) }
        self.remarks = remarks
        frameCount = capture.frames.count
    }

    /// What the kernel writes when the instruments play the tune's notes.
    public func playback(hardRestart: SIDHardRestartMode = .off) -> SIDRegisterCapture? {
        var settings = settings
        settings.hardRestart = hardRestart
        guard let melodic = SIDReperformance.capture(
            notes: notes + drumResets,
            instruments: sounds.map(\.instrument) + (drumResets.isEmpty ? [] : [Self.drumReset]),
            settings: settings, frames: frameCount
        ) else { return nil }
        return digi?.applying(to: melodic, settings: settings) ?? melodic
    }

    // MARK: Chip-wide findings

    private struct FilterUse {
        /// The setting most calls with a filtered voice have.
        var usualSetting = SIDFilterSetting()
        /// That setting, when the tune never leaves it.
        var staticSetting: SIDFilterSetting?
        var volumeMoves = false
    }

    private static func filterUse(in capture: SIDRegisterCapture) -> FilterUse {
        var use = FilterUse()
        let filtered = capture.frames.filter { frame in
            (0..<SIDVoiceLayout.chipVoiceCount).contains { frame.isRouted(voice: $0) && frame.voice($0).isGated }
        }
        if let usual = filtered.map(\.filter).mostFrequent {
            use.usualSetting = usual
            let share = Double(filtered.filter { $0.filter == usual }.count) / Double(filtered.count)
            if share >= staticFilterShare { use.staticSetting = usual }
        } else if let resting = capture.frames.map(\.filter).mostFrequent {
            // No voice is ever filtered, but the mode bits still reach the
            // output: with a mode switched on the 6581 plays quieter. So
            // the song rests on what the tune leaves in the registers.
            use.usualSetting = resting
        }
        // The first calls set the volume up; a change after them is meant.
        let volumes = Set(capture.frames.dropFirst(50).map(\.masterVolume))
        use.volumeMoves = volumes.count > 2
        return use
    }

    /// Takes tables from the least used instruments until the song's rows
    /// suffice. Returns how many instruments lost one.
    private static func keepTablesWithinLimit(_ instruments: inout [SIDInstrument]) -> Int {
        var pulseTables: [[SIDPulseTable.Segment]] = []
        var filterTables: [[SIDFilterTable.Segment]] = []
        var pulseRows = 0
        var filterRows = 0
        var dropped = 0
        for index in instruments.indices {
            var lost = false
            if let table = instruments[index].pulseTable, !pulseTables.contains(table.segments) {
                if pulseRows + table.segments.count > tableRowLimit {
                    instruments[index].pulseTable = nil
                    lost = true
                } else {
                    pulseRows += table.segments.count
                    pulseTables.append(table.segments)
                }
            }
            if let table = instruments[index].filterProgram?.table, !filterTables.contains(table.segments) {
                if filterRows + table.segments.count > tableRowLimit {
                    instruments[index].filterProgram?.table = nil
                    lost = true
                } else {
                    filterRows += table.segments.count
                    filterTables.append(table.segments)
                }
            }
            if lost { dropped += 1 }
        }
        return dropped
    }
}

extension SIDInstrument {
    /// Equal but for identity and name.
    func isSameSound(as other: SIDInstrument) -> Bool {
        var copy = other
        copy.id = id
        copy.name = name
        copy.color = color
        return copy == self
    }
}
